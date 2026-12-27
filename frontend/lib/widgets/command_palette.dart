import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

enum _SearchTab { all, artifacts, chats, projects, sessions, tasks, scheduled }

extension on _SearchTab {
  String get label => switch (this) {
        _SearchTab.all => 'All',
        _SearchTab.artifacts => 'Artifacts',
        _SearchTab.chats => 'Chats',
        _SearchTab.projects => 'Projects',
        _SearchTab.sessions => 'Sessions',
        _SearchTab.tasks => 'Tasks',
        _SearchTab.scheduled => 'Scheduled',
      };
}

class _SearchResult {
  final IconData icon;
  final String label;
  final String? subtitle;
  final String? stamp;
  final bool isFilterRow;
  final bool isAction;
  final VoidCallback action;

  const _SearchResult({
    required this.icon,
    required this.label,
    this.subtitle,
    this.stamp,
    this.isFilterRow = false,
    this.isAction = false,
    required this.action,
  });
}

/// Official Claude Desktop search / command palette modal.
class CommandPalette extends StatefulWidget {
  final AppState state;
  final VoidCallback onClose;

  const CommandPalette({super.key, required this.state, required this.onClose});

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final TextEditingController _controller = TextEditingController();
  late final FocusNode _focusNode;
  int _selected = 0;
  _SearchTab _tab = _SearchTab.all;
  List<_SearchResult> _visible = [];

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(onKeyEvent: _handleKey);
    _focusNode.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final alt = HardwareKeyboard.instance.isAltPressed;
    if (key == LogicalKeyboardKey.arrowDown) {
      _move(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) &&
        (_controller.text.isEmpty || alt)) {
      final dir = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      final tabs = _SearchTab.values;
      setState(() {
        _tab = tabs[(_tab.index + dir + tabs.length) % tabs.length];
        _selected = 0;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      widget.onClose();
      widget.state.startNewChat(mode: 'chat');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_visible.isNotEmpty) {
        final index = _selected.clamp(0, _visible.length - 1);
        _execute(_visible[index]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _move(int delta) {
    if (_visible.isEmpty) return;
    setState(() {
      _selected = (_selected + delta) % _visible.length;
      if (_selected < 0) _selected += _visible.length;
    });
  }

  void _execute(_SearchResult cmd) {
    if (cmd.isFilterRow) {
      final tabs = _SearchTab.values;
      setState(() {
        _tab = tabs[(_tab.index + 1) % tabs.length];
        _selected = 0;
      });
      return;
    }
    widget.onClose();
    cmd.action();
  }

  String _stamp(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(day).inDays;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (dt.year == now.year) return '${months[dt.month - 1]} ${dt.day}';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  List<_SearchResult> _buildResults(BuildContext context, AppState state, AppColors c) {
    final query = _controller.text.trim().toLowerCase();
    final results = <_SearchResult>[];

    void addConversations(Iterable<Conversation> convs) {
      for (final cv in convs) {
        final sub = cv.mode == 'code' ? 'Code' : cv.mode == 'cowork' ? 'Cowork' : 'Chat';
        results.add(_SearchResult(
          icon: cv.incognito ? Icons.visibility_off_outlined : Icons.chat_bubble_outline_rounded,
          label: cv.title,
          subtitle: query.isEmpty ? null : sub,
          stamp: _stamp(cv.updatedAt),
          action: () => state.openConversation(cv.id),
        ));
      }
    }

    void addArtifacts() {
      for (final a in state.savedArtifacts) {
        if (query.isNotEmpty && !a.title.toLowerCase().contains(query) && !a.language.toLowerCase().contains(query) && !a.code.toLowerCase().contains(query)) continue;
        results.add(_SearchResult(
          icon: Icons.description_outlined,
          label: a.title,
          subtitle: query.isEmpty ? null : 'Artifact · ${a.language.isEmpty ? 'text' : a.language}',
          stamp: _stamp(a.updatedAt.isNotEmpty ? a.updatedAt : a.createdAt),
          action: () => state.setSection('artifacts'),
        ));
      }
      for (final a in state.artifacts) {
        if (query.isNotEmpty && !a.title.toLowerCase().contains(query) && !a.language.toLowerCase().contains(query) && !a.code.toLowerCase().contains(query)) continue;
        results.add(_SearchResult(
          icon: Icons.article_outlined,
          label: a.title,
          subtitle: query.isEmpty ? null : 'Artifact · ${a.language.isEmpty ? 'code' : a.language}',
          stamp: _stamp(a.createdAt),
          action: () {
            if (a.conversationId.isNotEmpty) {
              state.openConversation(a.conversationId);
            } else {
              state.setSection('artifacts');
            }
          },
        ));
      }
    }

    if (query.isEmpty) {
      if (_tab == _SearchTab.artifacts) {
        addArtifacts();
        if (results.isEmpty) {
          results.add(_SearchResult(
            icon: Icons.add_rounded,
            label: 'New chat',
            isAction: true,
            action: () => state.startNewChat(mode: 'chat'),
          ));
        }
        return results;
      }
      // Recents: mix chats, artifacts and projects sorted by most recent.
      final recent = <_SearchResult>[];
      final chats = state.conversations.where((cv) => !cv.incognito).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final cv in chats.take(8)) {
        recent.add(_SearchResult(
          icon: Icons.chat_bubble_outline_rounded,
          label: cv.title,
          stamp: _stamp(cv.updatedAt),
          action: () => state.openConversation(cv.id),
        ));
      }
      final arts = state.savedArtifacts.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final a in arts.take(3)) {
        recent.add(_SearchResult(
          icon: Icons.description_outlined,
          label: a.title,
          stamp: _stamp(a.updatedAt.isNotEmpty ? a.updatedAt : a.createdAt),
          action: () => state.setSection('artifacts'),
        ));
      }
      for (final p in state.projects.take(2)) {
        recent.add(_SearchResult(
          icon: Icons.folder_outlined,
          label: p.name,
          stamp: _stamp(p.updatedAt.isNotEmpty ? p.updatedAt : p.createdAt),
          action: () => state.startNewChat(projectId: p.id),
        ));
      }
      results.addAll(recent);
      results.add(_SearchResult(
        icon: Icons.add_comment_outlined,
        label: 'New chat',
        isAction: true,
        action: () => state.startNewChat(mode: 'chat'),
      ));
      return results;
    }

    // Settings (only in the All tab and non-empty query)
    if (_tab == _SearchTab.all) {
      const settingsEntries = <(String, String)>[
        ('code', 'Code'),
        ('account', 'Account'),
        ('billing', 'Billing'),
        ('appearance', 'Appearance'),
        ('instructions', 'Your Claude'),
        ('tools', 'Capabilities'),
        ('notifications', 'Notifications'),
        ('privacy', 'Privacy'),
        ('wellbeing', 'Wellbeing'),
        ('plugins', 'Plugins'),
        ('desktop', 'Desktop app'),
        ('about', 'About'),
      ];
      for (final e in settingsEntries) {
        if (e.$2.toLowerCase().contains(query) || ('settings ${e.$2}').toLowerCase().contains(query) || query.split(' ').every((w) => e.$2.toLowerCase().contains(w))) {
          results.add(_SearchResult(
            icon: Icons.settings_outlined,
            label: 'Settings → ${e.$2}',
            action: () => state.openSettings(e.$1),
          ));
        }
      }
      results.add(_SearchResult(
        icon: Icons.filter_list_rounded,
        label: 'Filter by',
        isFilterRow: true,
        action: () {},
      ));
    }

    final tab = _tab;
    if (tab == _SearchTab.all || tab == _SearchTab.chats) {
      final matched = state.conversations.where((cv) {
        if (cv.incognito) return false;
        if (tab == _SearchTab.chats && cv.mode != 'chat') return false;
        return cv.title.toLowerCase().contains(query) || cv.mode.toLowerCase().contains(query);
      }).toList();
      addConversations(matched);
    }
    if (tab == _SearchTab.all || tab == _SearchTab.sessions) {
      final matched = state.conversations.where((cv) {
        if (cv.incognito) return false;
        if (tab == _SearchTab.sessions && cv.mode == 'chat') return false;
        return cv.title.toLowerCase().contains(query) || (tab == _SearchTab.sessions && cv.mode.toLowerCase().contains(query));
      }).toList();
      if (tab == _SearchTab.sessions) addConversations(matched);
    }
    if (tab == _SearchTab.all || tab == _SearchTab.tasks) {
      final matched = state.conversations.where((cv) {
        if (cv.incognito) return false;
        if (tab == _SearchTab.tasks && cv.mode != 'cowork') return false;
        return cv.title.toLowerCase().contains(query) || (tab == _SearchTab.tasks && cv.mode.toLowerCase().contains(query));
      }).toList();
      if (tab == _SearchTab.tasks) addConversations(matched);
    }
    if (tab == _SearchTab.all || tab == _SearchTab.artifacts) {
      addArtifacts();
    }
    if (tab == _SearchTab.all || tab == _SearchTab.projects) {
      for (final p in state.projects) {
        if (!p.name.toLowerCase().contains(query) && !p.description.toLowerCase().contains(query)) continue;
        results.add(_SearchResult(
          icon: Icons.folder_outlined,
          label: p.name,
          subtitle: 'Project',
          stamp: _stamp(p.updatedAt),
          action: () => state.startNewChat(projectId: p.id),
        ));
      }
    }
    if (tab == _SearchTab.all || tab == _SearchTab.scheduled) {
      for (final t in state.scheduledTasks) {
        if (!t.name.toLowerCase().contains(query) && !t.prompt.toLowerCase().contains(query) && !t.schedule.toLowerCase().contains(query)) continue;
        results.add(_SearchResult(
          icon: Icons.schedule_rounded,
          label: t.name,
          subtitle: 'Scheduled · ${t.schedule}',
          action: () => state.setSection('scheduled'),
        ));
      }
    }

    // If the query matched both, avoid duplicate chats from the All tab additions.
    final seen = <String>{};
    final deduped = <_SearchResult>[];
    for (final r in results) {
      if (r.isFilterRow) {
        deduped.add(r);
        continue;
      }
      final key = '${r.icon.codePoint}:${r.label}:${r.isAction}';
      if (seen.add(key)) deduped.add(r);
    }
    return deduped;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final c = AppColors.of(context);
    final query = _controller.text.trim();
    final all = _buildResults(context, state, c);
    _visible = all;
    final selected = all.isEmpty ? -1 : _selected.clamp(0, all.length - 1);

    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxHeight = math.max(300.0, math.min(580.0, constraints.maxHeight - 110));
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: ColoredBox(color: Colors.black.withValues(alpha: c.isDark ? 0.55 : 0.34)),
                ),
              ),
              Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.only(top: math.min(84, constraints.maxHeight * 0.12), left: 16, right: 16, bottom: 12),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 672, maxHeight: maxHeight),
                    child: Material(
                      color: c.surface,
                      elevation: 18,
                      shadowColor: Colors.black.withValues(alpha: 0.38),
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: c.border.withValues(alpha: 0.55)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(22, 8, 14, 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _controller,
                                      focusNode: _focusNode,
                                      autofocus: true,
                                      style: TextStyle(fontSize: 15, color: c.text),
                                      decoration: InputDecoration(
                                        filled: false,
                                        isDense: true,
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                        hintText: 'Search',
                                        hintStyle: TextStyle(fontSize: 15, color: c.faint),
                                      ),
                                      onChanged: (_) => setState(() => _selected = 0),
                                    ),
                                  ),
                                  InkWell(
                                    onTap: widget.onClose,
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(Icons.close_rounded, size: 19, color: c.muted),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                            SizedBox(
                              height: 44,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                children: [
                                  for (final t in _SearchTab.values)
                                    Center(
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 4),
                                        child: InkWell(
                                          onTap: () => setState(() {
                                            _tab = t;
                                            _selected = 0;
                                          }),
                                          borderRadius: BorderRadius.circular(8),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 110),
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                            decoration: BoxDecoration(
                                              color: _tab == t ? c.cardHover : Colors.transparent,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              t.label,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: _tab == t ? FontWeight.w600 : FontWeight.w500,
                                                color: _tab == t ? c.text : c.muted,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                            Flexible(
                              child: all.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 34),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.search_off_rounded, size: 26, color: c.faint),
                                          const SizedBox(height: 8),
                                          Text('No results for "$query"', style: TextStyle(fontSize: 13.5, color: c.muted)),
                                        ],
                                      ),
                                    )
                                  : ListView.builder(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                                      itemCount: all.length,
                                      itemBuilder: (context, index) {
                                        final item = all[index];
                                        final showRecents = query.isEmpty && index == 0 && !item.isAction;
                                        final showActions = query.isEmpty &&
                                            item.isAction &&
                                            (index == 0 || !all[index - 1].isAction);
                                        return Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            if (showRecents)
                                              Padding(
                                                padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                                                child: Text('Recents', style: TextStyle(fontSize: 12.5, color: c.muted)),
                                              ),
                                            if (showActions)
                                              Padding(
                                                padding: EdgeInsets.fromLTRB(8, index == 0 ? 2 : 16, 8, 8),
                                                child: Text('Actions', style: TextStyle(fontSize: 12.5, color: c.muted)),
                                              ),
                                            _resultRow(context, c, item, index, index == selected),
                                          ],
                                        );
                                      },
                                    ),
                            ),
                            if (query.isNotEmpty && all.isEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                                child: Align(alignment: Alignment.centerLeft, child: Text('Some artifacts may not show up yet.', style: TextStyle(fontSize: 12, color: c.faint))),
                              ),
                            Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              child: Row(
                                children: [
                                  _hint(c, 'Close', ['Esc']),
                                  const SizedBox(width: 14),
                                  _hint(c, 'Change type', ['←', '→']),
                                  const SizedBox(width: 14),
                                  _hint(c, 'Filters', ['/']),
                                  const SizedBox(width: 14),
                                  _hint(c, 'Actions', ['Alt', '↵']),
                                  const Spacer(),
                                  _hint(c, 'Compose', ['Tab'], trailing: true),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _resultRow(BuildContext context, AppColors c, _SearchResult item, int index, bool selected) {
    final rowPad = item.isFilterRow ? const EdgeInsets.symmetric(horizontal: 10, vertical: 7) : const EdgeInsets.symmetric(horizontal: 10, vertical: 9);
    final child = Row(
      children: [
        if (item.isFilterRow)
          Expanded(
            child: Row(
              children: [
                Text('Filter by', style: TextStyle(fontSize: 13, color: c.text)),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: c.cardHover, borderRadius: BorderRadius.circular(7)),
                  child: Text('Type: ${_tab == _SearchTab.all ? 'All' : _tab.label}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.muted)),
                ),
              ],
            ),
          )
        else ...[
          Icon(item.icon, size: 17, color: c.text.withValues(alpha: 0.8)),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text),
            ),
          ),
          if (item.subtitle != null && item.stamp == null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(item.subtitle!, style: TextStyle(fontSize: 11.5, color: c.faint)),
            ),
        ],
        if (item.stamp != null && item.stamp!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(item.stamp!, style: TextStyle(fontSize: 12, color: c.muted)),
          ),
        if (selected && !item.isFilterRow) ...[
          const SizedBox(width: 10),
          Icon(Icons.more_horiz_rounded, size: 17, color: c.muted),
          const SizedBox(width: 6),
          Container(
            width: 24,
            height: 22,
            decoration: BoxDecoration(color: c.isDark ? c.cardHover : const Color(0xFF141413), borderRadius: BorderRadius.circular(6)),
            alignment: Alignment.center,
            child: Icon(Icons.keyboard_return_rounded, size: 13, color: c.isDark ? c.text : Colors.white),
          ),
        ],
      ],
    );

    return MouseRegion(
      onEnter: (_) {
        if (!selected) setState(() => _selected = index);
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: HoverBuilder(
          onTap: () => _execute(item),
          builder: (context, hovering) => AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: rowPad,
            decoration: BoxDecoration(
              color: selected ? c.cardHover : (hovering ? c.card.withValues(alpha: 0.6) : Colors.transparent),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: selected && !item.isFilterRow ? c.border.withValues(alpha: 0.55) : Colors.transparent),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _hint(AppColors c, String label, List<String> keys, {bool trailing = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: c.muted)),
        const SizedBox(width: 5),
        for (final k in keys)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: c.border.withValues(alpha: 0.8)),
              ),
              alignment: Alignment.center,
              child: Text(k, style: TextStyle(fontSize: 10, color: c.muted, height: 1.1)),
            ),
          ),
      ],
    );
  }
}
