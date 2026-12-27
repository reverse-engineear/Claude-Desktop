import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n.dart';
import '../models.dart';
import '../screens/projects_view.dart' show openProjectEditor;
import '../theme.dart';
import 'common.dart';
import 'notifications_panel.dart';

class Sidebar extends StatefulWidget {
  const Sidebar({super.key});

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);

    return Container(
      width: 260,
      decoration: BoxDecoration(color: c.sidebar),
      child: Column(
        children: [
          _header(context, state, c),
          Expanded(child: _body(context, state, c)),
          _footer(context, state, c),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Header
  // ---------------------------------------------------------------------------

  Widget _header(BuildContext context, AppState state, AppColors c) {
    final isCode = state.section == 'code';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Column(
        children: [
          Row(
            children: [
              _headerIcon(
                context,
                c,
                icon: Icons.menu_rounded,
                tooltip: 'Hide sidebar (Ctrl+B)',
                onTap: () => state.setSidebarVisible(false),
              ),
              _headerIcon(
                context,
                c,
                icon: Icons.view_sidebar_outlined,
                tooltip: isCode ? 'Toggle workspace panel' : 'Toggle right panel',
                onTap: () {
                  if (isCode) {
                    state.workspacePanelOpen = !state.workspacePanelOpen;
                    state.refresh();
                  } else {
                    state.toggleChatPanel();
                  }
                },
              ),
              _headerIcon(
                context,
                c,
                icon: Icons.chevron_left_rounded,
                tooltip: 'Back',
                onTap: state.section == 'chat' && state.activeConversation != null
                    ? () => state.startNewChat()
                    : (state.section != 'chat' ? () => state.setSection('chat') : null),
              ),
              _headerIcon(
                context,
                c,
                icon: Icons.chevron_right_rounded,
                tooltip: 'Forward',
                onTap: null,
              ),
              const Spacer(),
            ],
          ),
          if (!isCode) ...[
            const SizedBox(height: 8),
            _newChatButton(context, state, c),
          ],
        ],
      ),
    );
  }

  Widget _headerIcon(BuildContext context, AppColors c, {required IconData icon, required String tooltip, VoidCallback? onTap, double iconSize = 19}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: iconSize, color: onTap == null ? c.faint.withValues(alpha: 0.45) : c.muted),
        ),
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
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : (c.isDark ? c.card : const Color(0xFFEAE8E1)),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            Icon(Icons.add_rounded, size: 18, color: c.text),
            const SizedBox(width: 8),
            Text('New', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
            const Spacer(),
            if (hovering)
              Text('Ctrl+N', style: TextStyle(fontSize: 11, color: c.faint)),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Main body
  // ---------------------------------------------------------------------------

  Widget _body(BuildContext context, AppState state, AppColors c) {
    if (state.section == 'code') return _codeBody(context, state, c);
    final lang = state.settings.language;
    var convs = state.conversations.where((cv) => !cv.incognito && (state.activeProjectId == null || cv.projectId == state.activeProjectId)).toList();
    if (state.chatListFilter == 'tasks') {
      convs = convs.where((cv) => cv.mode != 'chat').toList();
    } else if (state.chatListFilter == 'chats') {
      convs = convs.where((cv) => cv.mode == 'chat').toList();
    }
    if (state.chatListSort == 'alphabetical') {
      convs.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    final activeProject = state.projectById(state.activeProjectId);
    final showScheduled = state.chatListFilter == 'scheduled';

    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
      children: [
        _navItem(context, state, c, icon: Icons.search_rounded, label: tr(lang, 'search', 'Search'), section: '', onTap: state.toggleCommandPalette),
        _navItem(context, state, c, icon: Icons.folder_outlined, label: tr(lang, 'projects', 'Projects'), section: 'projects', showPlus: true),
        _navItem(context, state, c, icon: Icons.local_library_outlined, label: 'Your library', section: 'artifacts'),
        _navItem(context, state, c, icon: Icons.explore_outlined, label: 'Explore', section: 'explore', badge: 'Beta'),
        _navItem(context, state, c, icon: Icons.extension_outlined, label: 'Plugins', section: 'plugins'),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
          child: Row(
            children: [
              Expanded(
                child: HoverBuilder(
                  onTap: () {
                    state.chatsCollapsed = !state.chatsCollapsed;
                    state.refresh();
                  },
                  builder: (context, hovering) => Row(
                    children: [
                      Text('Chats and tasks', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                      const SizedBox(width: 4),
                      Icon(state.chatsCollapsed ? Icons.chevron_right_rounded : Icons.keyboard_arrow_down_rounded, size: 16, color: c.faint),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Filter chats and tasks',
                padding: EdgeInsets.zero,
                iconSize: 17,
                constraints: const BoxConstraints(minWidth: 220),
                icon: Icon(Icons.filter_list_rounded, size: 17, color: state.chatListFilter != 'all' || state.chatListSort != 'last_activity' ? c.accent : c.muted),
                onSelected: (v) {
                  if (v.startsWith('type:')) state.chatListFilter = v.substring(5);
                  if (v.startsWith('sort:')) state.chatListSort = v.substring(5);
                  state.refresh();
                },
                itemBuilder: (ctx) {
                  Widget item(String value, String label, {String? trailing, bool checked = false}) => Row(
                        children: [
                          SizedBox(width: 18, child: checked ? Icon(Icons.check_rounded, size: 14, color: c.accent) : null),
                          Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: c.text))),
                          if (trailing != null) Text(trailing, style: TextStyle(fontSize: 12, color: c.faint)),
                        ],
                      );
                  return [
                    PopupMenuItem(enabled: false, height: 26, child: Text('Type', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.faint))),
                    PopupMenuItem(value: 'type:all', height: 32, child: item('type:all', 'All', trailing: state.chatListFilter == 'all' ? 'All' : '', checked: state.chatListFilter == 'all')),
                    PopupMenuItem(value: 'type:chats', height: 32, child: item('type:chats', 'Chats', trailing: state.chatListFilter == 'chats' ? 'Chats' : '', checked: state.chatListFilter == 'chats')),
                    PopupMenuItem(value: 'type:tasks', height: 32, child: item('type:tasks', 'Tasks', trailing: state.chatListFilter == 'tasks' ? 'Tasks' : '', checked: state.chatListFilter == 'tasks')),
                    PopupMenuItem(value: 'type:scheduled', height: 32, child: item('type:scheduled', 'Scheduled', trailing: state.chatListFilter == 'scheduled' ? 'Scheduled' : '', checked: state.chatListFilter == 'scheduled')),
                    const PopupMenuDivider(),
                    PopupMenuItem(enabled: false, height: 26, child: Text('Sort by', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.faint))),
                    PopupMenuItem(value: 'sort:last_activity', height: 32, child: item('sort:last_activity', 'Last activity', checked: state.chatListSort == 'last_activity')),
                    PopupMenuItem(value: 'sort:alphabetical', height: 32, child: item('sort:alphabetical', 'Alphabetical', checked: state.chatListSort == 'alphabetical')),
                    const PopupMenuDivider(),
                    PopupMenuItem(enabled: false, height: 28, child: Text('Group by: None', style: TextStyle(fontSize: 12, color: c.faint))),
                  ];
                },
              ),
            ],
          ),
        ),
        if (!state.chatsCollapsed) ...[
          if (activeProject != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 2),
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
          const SizedBox(height: 2),
          if (showScheduled)
            if (state.scheduledTasks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 14, 8, 8),
                child: Text('No scheduled tasks yet.', style: TextStyle(fontSize: 12.5, color: c.faint)),
              )
            else
              ...state.scheduledTasks.map(
                (t) => Padding(
                  padding: const EdgeInsets.only(bottom: 1),
                  child: HoverBuilder(
                    onTap: () => state.setSection('scheduled'),
                    builder: (context, hovering) => Container(
                      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                      decoration: BoxDecoration(color: hovering ? c.card : Colors.transparent, borderRadius: BorderRadius.circular(8)),
                      child: Row(
                        children: [
                          Icon(Icons.schedule_rounded, size: 14, color: c.muted),
                          const SizedBox(width: 8),
                          Expanded(child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.text))),
                          Icon(Icons.chevron_right_rounded, size: 15, color: c.faint),
                        ],
                      ),
                    ),
                  ),
                ),
              )
          else if (convs.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 14, 8, 8),
              child: Text(
                activeProject != null ? 'No chats in this project yet.' : 'Your chats in ${state.modeLabel} mode will appear here.',
                style: TextStyle(fontSize: 12.5, color: c.faint, height: 1.5),
              ),
            )
          else
            ...convs.map((cv) => _ConversationRow(conversation: cv, active: state.activeConversation?.id == cv.id && state.section == 'chat')),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Code sidebar
  // ---------------------------------------------------------------------------

  Widget _codeBody(BuildContext context, AppState state, AppColors c) {
    final lang = state.settings.language;
    final codeConvs = state.conversations.where((cv) => !cv.incognito && cv.mode == 'code').toList();
    final workspacePath = state.workspacePath.trim();
    final projects = state.projects;
    final showFallbackProjects = projects.isEmpty && workspacePath.isEmpty;
    const placeholders = <(String, bool)>[
      ('Build the alignment grid demo', true),
      ('Migrate API client to fetch with retries', false),
      ('Fix race condition in upload queue', false),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
      children: [
        _navItem(
          context,
          state,
          c,
          icon: Icons.add_rounded,
          label: 'New session',
          section: '',
          onTap: () {
            state.startNewChat(mode: 'code', clearProject: true);
            state.setSection('code');
          },
        ),
        _navItem(context, state, c, icon: Icons.schedule_rounded, label: tr(lang, 'scheduled', 'Scheduled'), section: 'scheduled'),
        _navItem(context, state, c, icon: Icons.tune_rounded, label: 'Customize', section: 'customize', onTap: () => state.setCustomizeTab(0)),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 4, 4),
          child: Row(
            children: [
              Expanded(child: Text('Projects', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.faint, letterSpacing: 0.2))),
              Tooltip(
                message: tr(lang, 'projects', 'Projects'),
                child: HoverBuilder(
                  onTap: () => state.setSection('projects'),
                  builder: (context, hovering) => Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.create_new_folder_outlined, size: 15, color: hovering ? c.text : c.faint),
                  ),
                ),
              ),
            ],
          ),
        ),
        ...projects.map((p) => _codeFolderRow(
              c,
              name: p.name,
              active: state.activeProjectId == p.id,
              onTap: () {
                state.startNewChat(mode: 'code', projectId: p.id);
                state.setSection('code');
              },
            )),
        if (workspacePath.isNotEmpty)
          _codeFolderRow(
            c,
            name: _basename(workspacePath),
            tooltip: workspacePath,
            active: state.activeProjectId == null,
            onTap: () {
              final ws = state.workspacePath;
              state.startNewChat(mode: 'code', clearProject: true);
              state.setSection('code');
              state.setWorkspacePath(ws);
            },
          ),
        if (showFallbackProjects) ...const ['Acme Co.', 'local', 'app'].map((name) => _codeFolderRow(c, name: name, active: false, subdued: true)),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 4, 6),
          child: Row(
            children: [
              Expanded(child: Text('Recents', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text))),
              Tooltip(
                message: tr(lang, 'search', 'Search'),
                child: HoverBuilder(
                  onTap: state.toggleCommandPalette,
                  builder: (context, hovering) => Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.search_rounded, size: 16, color: hovering ? c.text : c.muted),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (codeConvs.isEmpty)
          ...placeholders.map((item) => _codePlaceholderRow(c, item.$1, filledDot: item.$2))
        else
          ...codeConvs.map((cv) => _ConversationRow(conversation: cv, active: state.activeConversation?.id == cv.id && state.section == 'chat', dark: true)),
      ],
    );
  }

  Widget _codeFolderRow(
    AppColors c, {
    required String name,
    String? tooltip,
    required bool active,
    VoidCallback? onTap,
    bool subdued = false,
  }) {
    final row = HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => Container(
        margin: const EdgeInsets.only(bottom: 1),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: active ? c.cardHover : (hovering && onTap != null ? c.card : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              Icons.folder_outlined,
              size: 16,
              color: subdued ? c.faint.withValues(alpha: 0.6) : (active ? c.text : c.muted),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: subdued ? c.muted.withValues(alpha: 0.55) : (active ? c.text : c.text.withValues(alpha: 0.86)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (tooltip == null) return row;
    return Tooltip(message: tooltip, child: row);
  }

  Widget _codePlaceholderRow(AppColors c, String title, {required bool filledDot}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: filledDot ? c.faint.withValues(alpha: 0.6) : Colors.transparent,
              border: filledDot ? null : Border.all(color: c.faint.withValues(alpha: 0.6), width: 1.1),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: c.muted.withValues(alpha: 0.55)),
            ),
          ),
        ],
      ),
    );
  }

  String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return path;
    return parts.last;
  }

  Widget _navItem(
    BuildContext context,
    AppState state,
    AppColors c, {
    required IconData icon,
    required String label,
    required String section,
    VoidCallback? onTap,
    String? badge,
    bool showPlus = false,
  }) {
    final selected = section.isNotEmpty && state.section == section;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: HoverBuilder(
        onTap: onTap ?? () => state.setSection(section),
        builder: (context, hovering) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? c.cardHover : (hovering ? c.card.withValues(alpha: 0.7) : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17, color: selected ? c.text : c.muted),
              const SizedBox(width: 10),
              Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: c.text))),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(5), border: Border.all(color: c.border)),
                  child: Text(badge, style: TextStyle(fontSize: 9.5, color: c.faint, fontWeight: FontWeight.w600)),
                ),
              if (showPlus && (hovering || selected))
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Tooltip(
                    message: 'New project',
                    child: InkWell(
                      onTap: () => openProjectEditor(context, state),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.add_rounded, size: 16, color: hovering ? c.text : c.muted),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Footer / account
  // ---------------------------------------------------------------------------

  Widget _footer(BuildContext context, AppState state, AppColors c) {
    final lang = state.settings.language;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.settings.remoteControlEnabled) ...[
            _remoteIndicator(context, state, c, lang),
            const SizedBox(height: 4),
          ],
          Row(
            children: [
              Expanded(child: _accountCard(context, state, c, lang)),
              const SizedBox(width: 2),
              _notificationsButton(context, state, c, lang),
            ],
          ),
        ],
      ),
    );
  }

  Widget _accountCard(BuildContext context, AppState state, AppColors c, String lang) {
    final name = _firstNonEmpty([
      state.account['name'],
      state.account['display_name'],
      state.account['email'],
      state.settings.displayName,
    ], 'Local account');
    final plan = _firstNonEmpty([
      state.account['plan'],
      state.account['plan_name'],
      state.account['tier'],
      state.account['subscription'],
    ], 'Free');
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return Builder(
      builder: (cardCtx) => HoverBuilder(
      onTap: () => _showProfileMenu(cardCtx, state, c, lang),
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(color: Color(0xFF6C5DD3), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(initial, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text('· ${_capitalize(plan)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted)),
            ),
            Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: c.faint),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _showProfileMenu(BuildContext context, AppState state, AppColors c, String lang) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay);
    final overlaySize = overlay.size;
    final email = _firstNonEmpty([state.account['email'], state.account['name']], 'local@claude.local');
    final name = _firstNonEmpty([state.account['name'], state.settings.displayName], 'Local account');
    final position = RelativeRect.fromRect(Rect.fromPoints(topLeft, bottomRight), Offset.zero & overlaySize);
    final selected = await showMenu<String>(
      context: context,
      position: position,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.border.withValues(alpha: 0.7))),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 52,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(email, style: TextStyle(fontSize: 12.5, color: c.muted)),
              Text(name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
            ],
          ),
        ),
        const PopupMenuDivider(height: 6),
        _menuItem(c, 'settings', Icons.settings_outlined, 'Settings', hint: 'Ctrl+,'),
        _menuItem(c, 'language', Icons.language_rounded, 'Language'),
        _menuItem(c, 'help', Icons.help_outline_rounded, 'Help', trailingIcon: Icons.chevron_right_rounded),
        const PopupMenuDivider(height: 8),
        _menuItem(c, 'upgrade', Icons.upgrade_rounded, 'Upgrade plan'),
        _menuItem(c, 'apps', Icons.grid_view_rounded, 'Get apps and extensions'),
        _menuItem(c, 'api', Icons.vpn_key_outlined, 'Get API keys', trailingIcon: Icons.open_in_new_rounded),
        const PopupMenuDivider(height: 8),
        _menuItem(c, 'logout', Icons.logout_rounded, 'Log out'),
      ],
    );
    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'settings':
        state.openSettings();
        break;
      case 'language':
        await _pickLanguage(context, state, c);
        break;
      case 'help':
        setState(() {});
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Help'),
            content: const SizedBox(
              width: 380,
              child: Text('Keyboard shortcuts:\n• Ctrl+N — New chat\n• Ctrl+Shift+K — Search\n• Ctrl+B — Toggle sidebar\n• Ctrl+, — Settings\n• Ctrl+Shift+O — Toggle right panel\n\nUse Settings → About and diagnostics to inspect the local engine.'),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
          ),
        );
        break;
      case 'upgrade':
        state.openSettings('billing');
        break;
      case 'apps':
        await _showAppsDialog(context, state, c);
        break;
      case 'api':
        state.openSettings('about');
        break;
      case 'logout':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Log out of Claude?'),
            content: const Text('This clone runs against your local engine account. You can sign back in by resetting or reconnecting your endpoint.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
            ],
          ),
        );
        if (ok == true && context.mounted) showToast(context, 'Local session stays signed in while the engine is running.');
        break;
    }
  }

  PopupMenuItem<String> _menuItem(AppColors c, String value, IconData icon, String label, {String? hint, IconData? trailingIcon}) {
    return PopupMenuItem<String>(
      value: value,
      height: 38,
      child: Row(
        children: [
          Icon(icon, size: 17, color: c.muted),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: TextStyle(fontSize: 13.5, color: c.text))),
          if (hint != null) Text(hint, style: TextStyle(fontSize: 11.5, color: c.faint)),
          if (trailingIcon != null) Icon(trailingIcon, size: 15, color: c.faint),
        ],
      ),
    );
  }

  Future<void> _pickLanguage(BuildContext context, AppState state, AppColors c) async {
    const locales = <(String, String)>[
      ('en', 'English'),
      ('zh-Hans', '简体中文'),
      ('ja-JP', '日本語'),
      ('ko-KR', '한국어'),
      ('es-ES', 'Español'),
      ('fr-FR', 'Français'),
      ('de-DE', 'Deutsch'),
      ('pt-BR', 'Português (Brasil)'),
      ('hi-IN', 'हिन्दी'),
      ('ar', 'العربية'),
      ('bn', 'বাংলা'),
    ];
    final pick = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Language'),
        children: [
          for (final l in locales)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, l.$1),
              child: Row(
                children: [
                  Expanded(child: Text(l.$2, style: TextStyle(fontSize: 13.5, color: c.text))),
                  if (state.settings.language == l.$1) Icon(Icons.check_rounded, size: 16, color: c.accent),
                ],
              ),
            ),
        ],
      ),
    );
    if (pick != null) {
      try {
        await state.updateSettings({'language': pick});
      } catch (e) {
        if (context.mounted) showToast(context, '$e', error: true);
      }
    }
  }

  Future<void> _showAppsDialog(BuildContext context, AppState state, AppColors c) async {
    const apps = <(String, String, IconData)>[
      ('Claude for Chrome', 'Browse, click, and fill forms with Claude alongside you.', Icons.public_rounded),
      ('Claude Code', 'Run Claude Code sessions from your desktop and CLI.', Icons.terminal_rounded),
      ('Claude in Slack', 'Bring Claude into channels and threads.', Icons.tag_rounded),
      ('Claude for Excel', 'Analyze and edit workbooks with Claude.', Icons.table_chart_outlined),
      ('Claude for Desktop', 'This Windows desktop app.', Icons.computer_rounded),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Get apps and extensions'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in apps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
                        alignment: Alignment.center,
                        child: Icon(a.$3, size: 18, color: c.text),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.$1, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
                            Text(a.$2, style: TextStyle(fontSize: 12, color: c.muted)),
                          ],
                        ),
                      ),
                      OutlinedButton(onPressed: () => showToast(ctx, '${a.$1} is not bundled with the local clone.'), child: const Text('Get')),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  Widget _notificationsButton(BuildContext context, AppState state, AppColors c, String lang) {
    final unread = state.notifications.where((n) => !n.read).length;
    return Tooltip(
      message: tr(lang, 'notifications'),
      child: HoverBuilder(
        onTap: () => _openNotifications(context, state),
        builder: (context, hovering) => Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: hovering ? c.cardHover : Colors.transparent, borderRadius: BorderRadius.circular(8)),
          alignment: Alignment.center,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.notifications_none_rounded, size: 18, color: unread > 0 ? c.accent : c.muted),
              if (unread > 0)
                Positioned(
                  right: -6,
                  top: -5,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 3.5),
                    decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(8)),
                    alignment: Alignment.center,
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Colors.white, height: 1.1),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openNotifications(BuildContext context, AppState state) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(16),
        child: NotificationsPanel(
          state: state,
          onClose: () => Navigator.of(ctx).pop(),
        ),
      ),
    );
  }

  Widget _remoteIndicator(BuildContext context, AppState state, AppColors c, String lang) {
    return Tooltip(
      message: tr(lang, 'remoteControl'),
      child: HoverBuilder(
        onTap: () => _showRemoteStatus(context, state, c, lang),
        builder: (context, hovering) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: hovering ? c.cardHover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: hovering ? c.border : Colors.transparent),
          ),
          child: Row(
            children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: c.success, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${tr(lang, 'remoteControl')} · paired',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: c.faint),
                ),
              ),
              Icon(Icons.wifi_tethering_rounded, size: 13, color: c.faint),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showRemoteStatus(BuildContext context, AppState state, AppColors c, String lang) async {
    try {
      final status = await state.remoteStatus();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr(lang, 'remoteControl')),
          content: SizedBox(
            width: 420,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
              child: SelectableText(
                prettyJson(status),
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.text, height: 1.45),
              ),
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  String _firstNonEmpty(List<dynamic> values, String fallback) {
    for (final v in values) {
      if (v == null) continue;
      final s = '$v'.trim();
      if (s.isNotEmpty) return s;
    }
    return fallback;
  }

  String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value[0].toUpperCase() + value.substring(1);
  }
}

class _ConversationRow extends StatelessWidget {
  final Conversation conversation;
  final bool active;
  final bool dark;

  const _ConversationRow({required this.conversation, required this.active, this.dark = false});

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
              color: active ? c.cardHover : (hovering ? c.card.withValues(alpha: 0.7) : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                if (conversation.incognito)
                  Icon(Icons.visibility_off_outlined, size: 13, color: c.faint)
                else if (conversation.mode != 'chat')
                  Icon(Icons.description_outlined, size: 13, color: c.muted)
                else
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: c.faint.withValues(alpha: 0.8), width: 1.1),
                    ),
                  ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    conversation.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.text.withValues(alpha: 0.9), fontWeight: active ? FontWeight.w500 : FontWeight.w400),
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
                    itemBuilder: (ctx) => const [
                      PopupMenuItem(value: 'rename', height: 36, child: Text('Rename')),
                      PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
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
