import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../theme.dart';
import '../widgets/artifact_code_view.dart';
import '../widgets/artifact_tiles.dart';
import '../widgets/common.dart';

class _LibItem {
  final String id;
  final String title;
  final String language;
  final String code;
  final String date;
  final bool saved;
  final String? conversationId;
  final String? conversationTitle;

  const _LibItem({
    required this.id,
    required this.title,
    required this.language,
    required this.code,
    required this.date,
    required this.saved,
    this.conversationId,
    this.conversationTitle,
  });
}

class LibraryView extends StatefulWidget {
  const LibraryView({super.key});

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  final TextEditingController _searchCtl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  int _tab = 1; // 0 Recents, 1 Artifacts, 2 Chats
  String _type = 'all';
  String _access = 'anyone';
  bool _grid = true;

  @override
  void dispose() {
    _searchCtl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<_LibItem> _items(AppState state) {
    final items = <_LibItem>[];
    for (final a in state.savedArtifacts) {
      items.add(_LibItem(
        id: 's:${a.id}',
        title: a.title,
        language: a.language,
        code: a.code,
        date: a.updatedAt.isNotEmpty ? a.updatedAt : a.createdAt,
        saved: true,
        conversationId: a.conversationId,
      ));
    }
    for (final a in state.artifacts) {
      items.add(_LibItem(
        id: 'd:${a.id}',
        title: a.title,
        language: a.language,
        code: a.code,
        date: a.createdAt,
        saved: false,
        conversationId: a.conversationId,
        conversationTitle: a.conversationTitle,
      ));
    }
    items.sort((a, b) => b.date.compareTo(a.date));
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final query = _searchCtl.text.trim().toLowerCase();
    final all = _items(state);
    final filtered = all.where((it) {
      if (query.isNotEmpty && !it.title.toLowerCase().contains(query) && !it.language.toLowerCase().contains(query)) return false;
      if (_type != 'all') {
        final lang = it.language.toLowerCase();
        switch (_type) {
          case 'docs':
            if (!(lang.contains('markdown') || lang.contains('text') || lang.contains('md') || lang.contains('doc'))) return false;
            break;
          case 'slides':
            if (!(lang.contains('slide') || lang.contains('ppt'))) return false;
            break;
          case 'sheets':
            if (!(lang.contains('csv') || lang.contains('sheet') || lang.contains('table'))) return false;
            break;
          default:
            break;
        }
      }
      return true;
    }).toList();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () => _searchFocus.requestFocus(),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(30, 24, 30, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      'Your library',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.4, fontFamily: 'Georgia'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _tabButton(c, 'Recents', 0),
                    const SizedBox(width: 18),
                    _tabButton(c, 'Artifacts', 1),
                    const SizedBox(width: 18),
                    _tabButton(c, 'Chats', 2),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 200,
                                height: 34,
                            child: TextField(
                              controller: _searchCtl,
                              focusNode: _searchFocus,
                              onChanged: (_) => setState(() {}),
                              style: TextStyle(fontSize: 13, color: c.text),
                              decoration: InputDecoration(
                                isDense: true,
                                filled: true,
                                fillColor: c.card,
                                hintText: 'Search',
                                hintStyle: TextStyle(fontSize: 13, color: c.faint),
                                prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.muted),
                                prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                suffixIcon: Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(4), border: Border.all(color: c.border.withValues(alpha: 0.7))),
                                        child: Text('Ctrl F', style: TextStyle(fontSize: 9.5, color: c.faint)),
                                      ),
                                    ],
                                  ),
                                ),
                                suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border)),
                                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _dropdown<String>(
                            context,
                            c,
                            label: 'Type',
                            value: _type,
                            items: const [('all', 'All'), ('docs', 'Docs'), ('slides', 'Slides'), ('sheets', 'Sheets'), ('design', 'Design'), ('whiteboard', 'Whiteboard')],
                            onChanged: (v) => setState(() => _type = v),
                          ),
                          _dropdown<String>(
                            context,
                            c,
                            label: 'Anyone',
                            value: _access,
                            items: const [('anyone', 'Anyone'), ('me', 'Only me'), ('shared', 'Shared')],
                            onChanged: (v) => setState(() => _access = v),
                          ),
                          const SizedBox(width: 4),
                          _viewToggle(c),
                          const SizedBox(width: 6),
                          _RoundIconButton(icon: Icons.filter_list_rounded, tooltip: 'Filters', onTap: () => setState(() => _type = 'all')),
                          const SizedBox(width: 8),
                          PopupMenuButton<String>(
                            tooltip: 'Create new',
                            offset: const Offset(0, 36),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            color: c.surface,
                            onSelected: (v) {
                              if (v == 'manager') {
                                state.setSection('artifact_manager');
                              } else {
                                state.startNewChat(mode: 'chat');
                                state.openChatPanel(v);
                              }
                            },
                            itemBuilder: (ctx) => [
                              for (final k in kArtifactKinds)
                                PopupMenuItem(
                                  value: k.id,
                                  height: 36,
                                  child: Row(
                                    children: [
                                      Icon(k.icon, size: 16, color: k.fg),
                                      const SizedBox(width: 8),
                                      Text(k.label, style: TextStyle(fontSize: 13, color: c.text)),
                                    ],
                                  ),
                                ),
                              const PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'manager',
                                height: 36,
                                child: Row(
                                  children: [
                                    Icon(Icons.widgets_outlined, size: 16, color: c.muted),
                                    const SizedBox(width: 8),
                                    Text('Artifact manager', style: TextStyle(fontSize: 13, color: c.text)),
                                  ],
                                ),
                              ),
                            ],
                            child: Container(
                              height: 34,
                              padding: const EdgeInsets.symmetric(horizontal: 13),
                              decoration: BoxDecoration(color: c.isDark ? c.accent : const Color(0xFF141413), borderRadius: BorderRadius.circular(10)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('New', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
                                  const SizedBox(width: 3),
                                  Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Colors.white.withValues(alpha: 0.9)),
                                ],
                              ),
                            ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _tab == 0
                ? _recentsTab(context, state, c, all)
                : _tab == 2
                    ? _chatsTab(context, state, c, query)
                    : _artifactsTab(context, state, c, filtered, all.isEmpty),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(AppColors c, String label, int index) {
    final active = _tab == index;
    return InkWell(
      onTap: () => setState(() => _tab = index),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 13.5, fontWeight: active ? FontWeight.w600 : FontWeight.w500, color: active ? c.text : c.muted)),
            const SizedBox(height: 5),
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 2,
              width: active ? 44 : 0,
              decoration: BoxDecoration(color: c.text, borderRadius: BorderRadius.circular(1)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dropdown<T>(BuildContext context, AppColors c, {required String label, required T value, required List<(T, String)> items, required ValueChanged<T> onChanged}) {
    return PopupMenuButton<T>(
      tooltip: label,
      offset: const Offset(0, 30),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: onChanged,
      itemBuilder: (ctx) => [
        for (final it in items)
          PopupMenuItem<T>(
            value: it.$1,
            height: 34,
            child: Row(
              children: [
                SizedBox(width: 18, child: it.$1 == value ? Icon(Icons.check_rounded, size: 14, color: c.accent) : null),
                Text(it.$2, style: TextStyle(fontSize: 13, color: c.text)),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
            const SizedBox(width: 2),
            Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: c.muted),
          ],
        ),
      ),
    );
  }

  Widget _viewToggle(AppColors c) {
    Widget btn(IconData icon, bool active, bool grid) => InkWell(
          onTap: () => setState(() => _grid = grid),
          borderRadius: BorderRadius.circular(7),
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? c.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              boxShadow: active ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4, offset: const Offset(0, 1))] : null,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 15, color: active ? c.text : c.muted),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(Icons.grid_view_rounded, _grid, true),
          btn(Icons.view_list_rounded, !_grid, false),
        ],
      ),
    );
  }

  Widget _artifactsTab(BuildContext context, AppState state, AppColors c, List<_LibItem> items, bool isEmpty) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 8, 30, 32),
      children: [
        Text('Make something new', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.muted)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 13,
          runSpacing: 12,
          children: [
            for (final k in kArtifactKinds)
              MakeSomethingTile(
                kind: k,
                onTap: () {
                  state.startNewChat(mode: 'chat');
                  state.openChatPanel(k.id);
                },
              ),
          ],
        ),
        const SizedBox(height: 22),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Center(
              child: Column(
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 28, color: c.faint),
                  const SizedBox(height: 8),
                  Text(isEmpty ? 'Your saved artifacts will appear here.' : 'No artifacts match your filters.', style: TextStyle(fontSize: 13.5, color: c.muted)),
                ],
              ),
            ),
          )
        else if (_grid)
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = (constraints.maxWidth / 220).floor().clamp(2, 4);
              const spacing = 16.0;
              final w = (constraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: 18,
                children: [
                  for (final it in items)
                    SizedBox(
                      width: w,
                      child: _ArtifactCard(
                        item: it,
                        onTap: () => _openPreview(context, state, it),
                        onDelete: it.saved
                            ? () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Delete artifact?'),
                                    content: Text('"${it.title}" will be permanently deleted.'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  try {
                                    await state.deleteSavedArtifact(it.id.substring(2));
                                  } catch (e) {
                                    if (context.mounted) showToast(context, '$e', error: true);
                                  }
                                }
                              }
                            : null,
                      ),
                    ),
                ],
              );
            },
          )
        else
          Column(
            children: [
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: HoverBuilder(
                    onTap: () => _openPreview(context, state, it),
                    builder: (context, hovering) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: hovering ? c.card : c.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border.withValues(alpha: 0.7)),
                      ),
                      child: Row(
                        children: [
                          Icon(_iconForLanguage(it.language), size: 17, color: c.muted),
                          const SizedBox(width: 10),
                          Expanded(child: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: c.text))),
                          Text(_friendlyDate(it.date), style: TextStyle(fontSize: 11.5, color: c.faint)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _recentsTab(BuildContext context, AppState state, AppColors c, List<_LibItem> artifacts) {
    final rows = <(IconData, String, String, String, VoidCallback)>[];
    for (final it in artifacts.take(10)) {
      rows.add((_iconForLanguage(it.language), it.title, 'Artifact', _friendlyDate(it.date), () => _openPreview(context, state, it)));
    }
    final chats = state.conversations.where((cv) => !cv.incognito).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final cv in chats.take(10)) {
      rows.add((Icons.chat_bubble_outline_rounded, cv.title, cv.mode == 'code' ? 'Code' : cv.mode == 'cowork' ? 'Cowork' : 'Chat', _friendlyDate(cv.updatedAt), () => state.openConversation(cv.id)));
    }
    if (rows.isEmpty) {
      return Center(child: Text('Nothing here yet. Start a chat or make something new.', style: TextStyle(fontSize: 13.5, color: c.muted)));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 10, 30, 28),
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: HoverBuilder(
              onTap: r.$5,
              builder: (context, hovering) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  color: hovering ? c.card : c.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border.withValues(alpha: 0.7)),
                ),
                child: Row(
                  children: [
                    Icon(r.$1, size: 17, color: c.muted),
                    const SizedBox(width: 10),
                    Expanded(child: Text(r.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: c.text))),
                    Text(r.$3, style: TextStyle(fontSize: 11.5, color: c.muted)),
                    const SizedBox(width: 10),
                    Text(r.$4, style: TextStyle(fontSize: 11.5, color: c.faint)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _chatsTab(BuildContext context, AppState state, AppColors c, String query) {
    final chats = state.conversations.where((cv) => !cv.incognito && (query.isEmpty || cv.title.toLowerCase().contains(query))).toList();
    if (chats.isEmpty) {
      return Center(child: Text('No chats yet.', style: TextStyle(fontSize: 13.5, color: c.muted)));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 10, 30, 28),
      children: [
        for (final cv in chats)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: HoverBuilder(
              onTap: () => state.openConversation(cv.id),
              builder: (context, hovering) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  color: hovering ? c.card : c.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border.withValues(alpha: 0.7)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.chat_bubble_outline_rounded, size: 16, color: c.muted),
                    const SizedBox(width: 10),
                    Expanded(child: Text(cv.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: c.text))),
                    Text(cv.mode == 'code' ? 'Code' : cv.mode == 'cowork' ? 'Cowork' : 'Chat', style: TextStyle(fontSize: 11.5, color: c.muted)),
                    const SizedBox(width: 10),
                    Text(_friendlyDate(cv.updatedAt), style: TextStyle(fontSize: 11.5, color: c.faint)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _openPreview(BuildContext context, AppState state, _LibItem it) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ArtifactPreviewDialog(item: it, state: state),
    );
  }

  IconData _iconForLanguage(String lang) {
    final l = lang.toLowerCase();
    if (l.contains('html')) return Icons.language_rounded;
    if (l.contains('svg')) return Icons.brush_outlined;
    if (l.contains('markdown') || l.contains('md') || l.contains('text')) return Icons.description_outlined;
    if (l.contains('csv') || l.contains('json')) return Icons.table_chart_outlined;
    return Icons.code_rounded;
  }
}

class _ArtifactCard extends StatelessWidget {
  final _LibItem item;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  const _ArtifactCard({required this.item, required this.onTap, this.onDelete});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final palette = _paletteFor(item.language);
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 148,
            decoration: BoxDecoration(
              color: palette.$1,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: hovering ? c.border : Colors.transparent),
              boxShadow: hovering
                  ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08), blurRadius: 16, offset: const Offset(0, 5))]
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: palette.$2.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      alignment: Alignment.center,
                      child: Icon(item.language.toLowerCase().contains('svg') ? Icons.brush_outlined : Icons.article_outlined, size: 30, color: palette.$2),
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  top: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(6)),
                    child: Text(item.language.isEmpty ? 'code' : item.language, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: palette.$2)),
                  ),
                ),
                if (onDelete != null)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: PopupMenuButton<String>(
                      tooltip: 'Artifact options',
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.more_horiz_rounded, size: 17, color: palette.$2.withValues(alpha: 0.8)),
                      onSelected: (v) {
                        if (v == 'delete') onDelete!();
                      },
                      itemBuilder: (ctx) => const [PopupMenuItem(value: 'delete', height: 34, child: Text('Delete'))],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text)),
          const SizedBox(height: 2),
          Text(_friendlyDate(item.date), style: TextStyle(fontSize: 11.5, color: c.muted)),
        ],
      ),
    );
  }

  (Color, Color) _paletteFor(String lang) {
    final l = lang.toLowerCase();
    if (l.contains('html') || l.contains('svg')) return (const Color(0xFFEDE4F5), const Color(0xFF6A4C93));
    if (l.contains('markdown') || l.contains('text')) return (const Color(0xFFE3ECF9), const Color(0xFF355C9A));
    if (l.contains('csv') || l.contains('json')) return (const Color(0xFFDFF0E2), const Color(0xFF2E7D43));
    if (l.contains('css')) return (const Color(0xFFFBE6D8), const Color(0xFF9B4F2B));
    return (const Color(0xFFF3E6C8), const Color(0xFF7A5B2E));
  }
}

class _ArtifactPreviewDialog extends StatefulWidget {
  final _LibItem item;
  final AppState state;

  const _ArtifactPreviewDialog({required this.item, required this.state});

  @override
  State<_ArtifactPreviewDialog> createState() => _ArtifactPreviewDialogState();
}

class _ArtifactPreviewDialogState extends State<_ArtifactPreviewDialog> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final it = widget.item;
    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.all(40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 640),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 10),
              child: Row(
                children: [
                  Icon(Icons.article_outlined, size: 18, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text))),
                  Pill(it.language.isEmpty ? 'code' : it.language, color: c.muted, fontSize: 10.5),
                  const SizedBox(width: 6),
                  IconButton(onPressed: () => Navigator.pop(context), icon: Icon(Icons.close_rounded, size: 18, color: c.muted)),
                ],
              ),
            ),
            Divider(height: 1, color: c.border),
            Expanded(
              child: ArtifactCodeView(
                code: it.code,
                language: it.language,
                wrap: true,
                findQuery: '',
                filterOnlyMatches: false,
                activeMatchLine: null,
                controller: _scroll,
              ),
            ),
            Divider(height: 1, color: c.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
              child: Row(
                children: [
                  if (it.conversationId != null && it.conversationId!.isNotEmpty)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.state.openConversation(it.conversationId!);
                      },
                      icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                      label: const Text('Open chat'),
                    ),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _RoundIconButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Tooltip(
      message: tooltip,
      child: HoverBuilder(
        onTap: onTap,
        builder: (context, hovering) => Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: hovering ? c.card : Colors.transparent, borderRadius: BorderRadius.circular(8)),
          alignment: Alignment.center,
          child: Icon(icon, size: 17, color: c.muted),
        ),
      ),
    );
  }
}

String _friendlyDate(String raw) {
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[dt.month - 1]} ${dt.day}';
}
