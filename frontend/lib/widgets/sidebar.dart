import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);

    return Container(
      width: 282,
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          _header(context, state, c),
          Expanded(child: _body(context, state, c)),
          _footer(context, state, c),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, AppState state, AppColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 6),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 16, color: Colors.white),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Claude', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.3, height: 1.1)),
                    Text('Desktop Clone', style: TextStyle(fontSize: 10.5, color: c.faint, letterSpacing: 0.2, height: 1.3)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.tune_rounded, size: 19),
                onPressed: () => state.setSection('settings'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _modeSwitcher(context, state, c),
          const SizedBox(height: 10),
          _newChatButton(context, state, c),
        ],
      ),
    );
  }

  Widget _modeSwitcher(BuildContext context, AppState state, AppColors c) {
    final modes = [
      ('chat', 'Chat', Icons.chat_bubble_outline_rounded),
      ('code', 'Code', Icons.terminal_rounded),
      ('cowork', 'Cowork', Icons.work_outline_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
      child: Row(
        children: modes.map((m) {
          final selected = state.sessionMode == m.$1;
          return Expanded(
            child: HoverBuilder(
              onTap: () {
                state.setSection('chat');
                state.setSessionMode(m.$1);
              },
              builder: (context, hovering) => AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  color: selected ? c.surface : (hovering ? c.cardHover : Colors.transparent),
                  borderRadius: BorderRadius.circular(7),
                  boxShadow: selected ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.07), blurRadius: 4, offset: const Offset(0, 1))] : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(m.$3, size: 14, color: selected ? c.accent : c.muted),
                    const SizedBox(width: 5),
                    Text(m.$2, style: TextStyle(fontSize: 12.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.text : c.muted)),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _newChatButton(BuildContext context, AppState state, AppColors c) {
    return HoverBuilder(
      onTap: () {
        state.setSection('chat');
        state.startNewChat(clearProject: true);
      },
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : c.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Icon(Icons.add_rounded, size: 18, color: c.accent),
            const SizedBox(width: 6),
            Expanded(child: Text('New chat', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(5), border: Border.all(color: c.border)),
              child: Text('⌘K', style: TextStyle(fontSize: 10, color: c.faint, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppState state, AppColors c) {
    final convs = state.visibleConversations.where((cv) => state.activeProjectId == null || cv.projectId == state.activeProjectId).toList();
    final activeProject = state.projectById(state.activeProjectId);
    final groups = <String, List<Conversation>>{};
    for (final cv in convs) {
      groups.putIfAbsent(dayGroupLabel(cv.updatedAt), () => []).add(cv);
    }
    final groupOrder = ['Today', 'Yesterday', 'Previous 7 days', 'Previous 30 days', 'Older'];

    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      children: [
        _navItem(context, state, c, icon: Icons.folder_outlined, label: 'Projects', section: 'projects', trailing: state.projects.isEmpty ? null : '${state.projects.length}'),
        _navItem(context, state, c, icon: Icons.widgets_outlined, label: 'Artifacts', section: 'artifacts', trailing: state.artifacts.isEmpty ? null : '${state.artifacts.length}'),
        _navItem(context, state, c, icon: Icons.extension_outlined, label: 'Customize', section: 'customize', trailing: state.mcpServers.isEmpty ? null : '${state.mcpServers.length} MCP'),
        const SizedBox(height: 8),
        Divider(color: c.border, height: 1),
        const SizedBox(height: 8),
        const _ConversationSearchField(),
        if (activeProject != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 2),
            child: Row(
              children: [
                Icon(Icons.folder_open_rounded, size: 14, color: c.accent),
                const SizedBox(width: 6),
                Expanded(child: Text(activeProject.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.text))),
                GestureDetector(
                  onTap: () {
                    state.activeProjectId = null;
                    state.refresh();
                  },
                  child: Icon(Icons.close_rounded, size: 14, color: c.faint),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        if (convs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
            child: Text(
              activeProject != null
                  ? 'No chats in this project yet.'
                  : state.conversationSearch.trim().isNotEmpty
                      ? 'No chats match "${state.conversationSearch.trim()}".'
                      : 'Your chats in ${state.modeLabel} mode will appear here.',
              style: TextStyle(fontSize: 12.5, color: c.faint, height: 1.5),
            ),
          ),
        for (final label in groupOrder)
          if (groups[label] != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.faint, letterSpacing: 0.3)),
            ),
            ...groups[label]!.map((cv) => _ConversationRow(conversation: cv, active: state.activeConversation?.id == cv.id && state.section == 'chat')),
          ],
      ],
    );
  }

  Widget _navItem(BuildContext context, AppState state, AppColors c, {required IconData icon, required String label, required String section, String? trailing}) {
    final selected = state.section == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: HoverBuilder(
        onTap: () => state.setSection(section),
        builder: (context, hovering) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.cardHover : (hovering ? c.card : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: selected ? c.text : c.muted),
              const SizedBox(width: 9),
              Expanded(child: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: c.text))),
              if (trailing != null)
                Text(trailing, style: TextStyle(fontSize: 11.5, color: c.faint, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, AppState state, AppColors c) {
    final ep = state.selectedEndpoint;
    final model = state.selectedModelInfo;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
      child: Column(
        children: [
          HoverBuilder(
            onTap: () => state.setSection('customize'),
            builder: (context, hovering) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: hovering ? c.cardHover : c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(7)),
                    alignment: Alignment.center,
                    child: Text(
                      (model?.name ?? state.selectedModel).isEmpty ? '?' : (model?.name ?? state.selectedModel).characters.first.toUpperCase(),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.accent),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(model?.name ?? (state.selectedModel.isEmpty ? 'No model selected' : state.selectedModel), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text, height: 1.2)),
                        const SizedBox(height: 1),
                        Text(ep?.name ?? 'No endpoint', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.faint, height: 1.2)),
                      ],
                    ),
                  ),
                  Icon(Icons.unfold_more_rounded, size: 15, color: c.faint),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              _statusDot(c, ok: state.booted, label: state.booted ? 'Backend connected' : 'Offline'),
              const Spacer(),
              Text('${state.connectedMcpCount}/${state.mcpServers.length} MCP', style: TextStyle(fontSize: 10.5, color: c.faint)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusDot(AppColors c, {required bool ok, required String label}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(color: ok ? c.success : c.danger, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 10.5, color: c.faint)),
      ],
    );
  }
}

class _ConversationSearchField extends StatefulWidget {
  const _ConversationSearchField();

  @override
  State<_ConversationSearchField> createState() => _ConversationSearchFieldState();
}

class _ConversationSearchFieldState extends State<_ConversationSearchField> {
  final TextEditingController _controller = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (_controller.text != state.conversationSearch) {
      final text = state.conversationSearch;
      _controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
        child: TextField(
          controller: _controller,
          style: TextStyle(fontSize: 12.5, color: c.text),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 9),
            hintText: 'Search chats',
            hintStyle: TextStyle(fontSize: 12.5, color: c.faint),
            prefixIcon: Padding(padding: const EdgeInsets.only(left: 9, right: 6), child: Icon(Icons.search_rounded, size: 15, color: c.faint)),
            prefixIconConstraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            suffixIcon: state.conversationSearch.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: Icon(Icons.close_rounded, size: 15, color: c.muted),
                    onPressed: () {
                      _controller.clear();
                      state.clearConversationSearch();
                    },
                  )
                : null,
            suffixIconConstraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          ),
          onChanged: state.setConversationSearch,
        ),
      ),
    );
  }
}

class _ConversationRow extends StatelessWidget {
  final Conversation conversation;
  final bool active;

  const _ConversationRow({required this.conversation, required this.active});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, listen: false);
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: HoverBuilder(
        onTap: () => state.openConversation(conversation.id),
        builder: (context, hovering) {
          return Container(
            padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
            decoration: BoxDecoration(
              color: active ? c.cardHover : (hovering ? c.card : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                if (conversation.incognito) ...[
                  Icon(Icons.visibility_off_outlined, size: 13, color: c.faint),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    conversation.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: active ? c.text : c.text.withValues(alpha: 0.86), fontWeight: active ? FontWeight.w600 : FontWeight.w400),
                  ),
                ),
                if (hovering || active)
                  PopupMenuButton<String>(
                    tooltip: 'Chat options',
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    icon: Icon(Icons.more_horiz_rounded, color: c.faint, size: 16),
                    onSelected: (value) async {
                      if (value == 'rename') {
                        final controller = TextEditingController(text: conversation.title);
                        final name = await showDialog<String>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Rename chat'),
                            content: TextField(
                              controller: controller,
                              autofocus: true,
                              decoration: const InputDecoration(hintText: 'Chat title'),
                              onSubmitted: (v) => Navigator.pop(ctx, v),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Rename')),
                            ],
                          ),
                        );
                        if (name != null && name.trim().isNotEmpty) {
                          try {
                            await state.renameConversation(conversation.id, name.trim());
                          } catch (e) {
                            if (context.mounted) showToast(context, '$e', error: true);
                          }
                        }
                      } else if (value == 'delete') {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Delete chat?'),
                            content: Text('"${conversation.title}" will be permanently deleted.'),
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
                        if (ok == true) {
                          try {
                            await state.deleteConversation(conversation.id);
                          } catch (e) {
                            if (context.mounted) showToast(context, '$e', error: true);
                          }
                        }
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(value: 'rename', height: 36, child: Text('Rename')),
                      const PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
