import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../theme.dart';
import 'artifact_tiles.dart';
import 'common.dart';

/// Right-hand chat panel that matches Claude Desktop's artifact workspace:
/// an empty "Make something new" grid and inline Docs / Sheets / Slides /
/// Whiteboard / Design editors with a tab strip, toolbar and floating bar.
class ChatRightPanel extends StatelessWidget {
  const ChatRightPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final kind = state.chatPanelKind.isEmpty ? null : artifactKindById(state.chatPanelKind);

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.border.withValues(alpha: 0.8))),
      ),
      child: Column(
        children: [
          _tabBar(context, state, c, kind),
          Expanded(
            child: kind == null
                ? _EmptyPanel(state: state)
                : KeyedSubtree(
                    key: ValueKey(kind.id),
                    child: _EditorArea(kind: kind, state: state),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tabBar(BuildContext context, AppState state, AppColors c, ArtifactKind? kind) {
    if (kind == null) {
      return Container(
        height: 44,
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.75))),
        ),
      );
    }
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.75))),
      ),
      padding: const EdgeInsets.only(left: 10, right: 8),
      child: Row(
        children: [
          Container(
            height: 32,
              constraints: const BoxConstraints(maxWidth: 230),
              padding: const EdgeInsets.only(left: 8, right: 2),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: c.border.withValues(alpha: 0.85)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 19,
                    height: 19,
                    decoration: BoxDecoration(color: kind.bg, borderRadius: BorderRadius.circular(5)),
                    alignment: Alignment.center,
                    child: Icon(kind.icon, size: 12, color: kind.fg),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      state.chatPanelTitle.trim().isEmpty ? 'Untitled' : state.chatPanelTitle.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.more_horiz_rounded, size: 15, color: c.muted),
                  InkWell(
                    onTap: state.closeChatPanel,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.close_rounded, size: 14, color: c.muted),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Choose another format',
            child: InkWell(
              onTap: () => state.setChatPanelKind(''),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.add_rounded, size: 19, color: c.muted),
              ),
            ),
          ),
          const Spacer(),
          Tooltip(
            message: 'Expand panel',
            child: InkWell(
              onTap: () => showToast(context, 'The panel is already expanded to half the window.'),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.open_in_full_rounded, size: 16, color: c.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyPanel extends StatelessWidget {
  final AppState state;

  const _EmptyPanel({required this.state});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 296,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text('Make something new', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.muted)),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        for (final id in ['docs', 'slides', 'design'])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: MakeSomethingCompact(
                              kind: artifactKindById(id),
                              onTap: () => state.openChatPanel(id),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      children: [
                        for (final id in ['sheets', 'whiteboard'])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: MakeSomethingCompact(
                              kind: artifactKindById(id),
                              onTap: () => state.openChatPanel(id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text('Open a file, artifact, or page to see it here.', style: TextStyle(fontSize: 12.5, color: c.muted)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditorArea extends StatelessWidget {
  final ArtifactKind kind;
  final AppState state;

  const _EditorArea({required this.kind, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      color: c.surface,
      child: Column(
        children: [
          _toolbar(context, c),
          Expanded(
            child: switch (kind.id) {
              'docs' => _DocsEditor(state: state),
              'sheets' => _SheetsEditor(state: state),
              'slides' => _SlidesEditor(state: state),
              'whiteboard' => _WhiteboardEditor(state: state),
              _ => _DesignEditor(state: state),
            },
          ),
        ],
      ),
    );
  }

  Widget _toolbar(BuildContext context, AppColors c) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(Icons.file_copy_outlined, size: 17, color: c.muted),
          const SizedBox(width: 4),
          Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: c.muted),
          const Spacer(),
          PopupMenuButton<String>(
            tooltip: 'Editing mode',
            offset: const Offset(0, 30),
            color: c.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            onSelected: (v) => showToast(context, v == 'suggest' ? 'Suggestion mode enabled' : 'Editing mode enabled'),
            itemBuilder: (ctx) => const [
              PopupMenuItem(value: 'edit', height: 34, child: Text('Editing')),
              PopupMenuItem(value: 'suggest', height: 34, child: Text('Suggesting')),
              PopupMenuItem(value: 'view', height: 34, child: Text('Viewing')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_outlined, size: 15, color: c.muted),
                  const SizedBox(width: 5),
                  Text('Editing', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
                  Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: c.muted),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Comments',
            child: InkWell(
              onTap: () => showToast(context, 'Comments are available while editing.'),
              borderRadius: BorderRadius.circular(7),
              child: Padding(padding: const EdgeInsets.all(5), child: Icon(Icons.chat_bubble_outline_rounded, size: 16, color: c.muted)),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Share',
            child: InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: state.chatPanelTitle.isEmpty ? 'Untitled' : state.chatPanelTitle));
                showToast(context, 'Copied a share link for this ${kind.label.toLowerCase()}.');
              },
              borderRadius: BorderRadius.circular(7),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.ios_share_rounded, size: 15, color: c.muted),
                    const SizedBox(width: 5),
                    Text('Share', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Docs
// -----------------------------------------------------------------------------

class _DocsEditor extends StatefulWidget {
  final AppState state;
  const _DocsEditor({required this.state});

  @override
  State<_DocsEditor> createState() => _DocsEditorState();
}

class _DocsEditorState extends State<_DocsEditor> {
  late final TextEditingController _title;
  late final TextEditingController _body;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.state.chatPanelTitle == 'Untitled' ? '' : widget.state.chatPanelTitle);
    _body = TextEditingController(text: widget.state.chatPanelBody);
    _title.addListener(_save);
    _body.addListener(_save);
  }

  void _save() {
    widget.state.chatPanelTitle = _title.text.trim().isEmpty ? 'Untitled' : _title.text.trim();
    widget.state.chatPanelBody = _body.text;
  }

  @override
  void dispose() {
    _title.removeListener(_save);
    _body.removeListener(_save);
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(44, 28, 44, 90),
          children: [
            TextField(
              controller: _title,
              style: TextStyle(fontSize: 36, fontFamily: 'Georgia', fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.5),
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Title',
                hintStyle: TextStyle(fontSize: 36, fontFamily: 'Georgia', color: c.faint.withValues(alpha: 0.75)),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _body,
              maxLines: null,
              minLines: 12,
              style: TextStyle(fontSize: 14.5, color: c.text, height: 1.55),
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Start typing',
                hintStyle: TextStyle(fontSize: 15, color: c.faint),
              ),
            ),
          ],
        ),
        Positioned(left: 0, right: 0, bottom: 14, child: _BottomBar(kind: 'docs', state: widget.state)),
      ],
    );
  }
}

class _BottomBar extends StatelessWidget {
  final String kind;
  final AppState state;

  const _BottomBar({required this.kind, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.border.withValues(alpha: 0.8)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.32 : 0.09), blurRadius: 14, offset: const Offset(0, 3))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _barIcon(c, Icons.grid_on_rounded, 'Table'),
            _barIcon(c, Icons.chat_bubble_outline_rounded, 'Comment'),
            _barIcon(c, Icons.format_list_bulleted_rounded, 'List'),
            _barIcon(c, Icons.add_rounded, 'Insert'),
            _barIcon(c, Icons.more_horiz_rounded, 'More'),
            const SizedBox(width: 4),
            Container(width: 1, height: 18, color: c.border),
            const SizedBox(width: 6),
            InkWell(
              onTap: () => _askClaude(context, state, kind),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome_outlined, size: 13, color: c.text),
                    const SizedBox(width: 5),
                    Text('Ask Claude', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.text)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _barIcon(AppColors c, IconData icon, String tip) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: () {},
        borderRadius: BorderRadius.circular(7),
        child: Padding(padding: const EdgeInsets.all(6), child: Icon(icon, size: 15, color: c.muted)),
      ),
    );
  }

  Future<void> _askClaude(BuildContext context, AppState state, String kindLabel) async {
    final ctl = TextEditingController();
    final prompt = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Ask Claude about this ${kindLabel.isEmpty ? 'document' : kindLabel}'),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: ctl,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(hintText: 'e.g. Summarize this into five bullets'),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Ask')),
        ],
      ),
    );
    if (!context.mounted || prompt == null || prompt.isEmpty) return;
    final title = state.chatPanelTitle;
    final body = state.chatPanelBody;
    state.closeChatPanel();
    if (state.messages.isEmpty) {
      state.startNewChat(mode: 'chat');
    }
    final contextText = body.trim().isEmpty ? '' : '\n\nDocument "${title.isEmpty ? 'Untitled' : title}":\n$body';
    await state.sendMessage('$prompt$contextText');
  }
}

// -----------------------------------------------------------------------------
// Sheets
// -----------------------------------------------------------------------------

class _SheetsEditor extends StatefulWidget {
  final AppState state;
  const _SheetsEditor({required this.state});

  @override
  State<_SheetsEditor> createState() => _SheetsEditorState();
}

class _SheetsEditorState extends State<_SheetsEditor> {
  static const _cols = 6;
  static const _rows = 18;
  late List<List<String>> _cells;
  int _selRow = 0;
  int _selCol = 0;

  @override
  void initState() {
    super.initState();
    final initial = List.generate(_rows, (_) => List.generate(_cols, (_) => ''));
    try {
      if (widget.state.chatPanelBody.trim().startsWith('[')) {
        final parsed = jsonDecode(widget.state.chatPanelBody);
        if (parsed is List) {
          for (var r = 0; r < _rows && r < parsed.length; r++) {
            final row = parsed[r];
            if (row is List) {
              for (var c0 = 0; c0 < _cols && c0 < row.length; c0++) {
                initial[r][c0] = '${row[c0] ?? ''}';
              }
            }
          }
        }
      }
    } catch (_) {
      // Start with an empty grid if the persisted payload is not valid JSON.
    }
    _cells = initial;
  }

  void _save() {
    widget.state.chatPanelBody = jsonEncode(_cells);
    if (widget.state.chatPanelTitle == 'Untitled') widget.state.chatPanelTitle = 'Untitled spreadsheet';
  }

  String _colName(int i) => String.fromCharCode(65 + i);

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Stack(
      children: [
        Column(
          children: [
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.7)))),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 24,
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(5), border: Border.all(color: c.border.withValues(alpha: 0.7))),
                    alignment: Alignment.center,
                    child: Text('${_colName(_selCol)}${_selRow + 1}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.text)),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.functions_rounded, size: 15, color: c.faint),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_cells[_selRow][_selCol].isEmpty ? '' : _cells[_selRow][_selCol], maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.text))),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _corner(c),
                          for (var c0 = 0; c0 < _cols; c0++) _headerCell(c, _colName(c0), width: 104),
                        ],
                      ),
                      for (var r = 0; r < _rows; r++)
                        Row(
                          children: [
                            _headerCell(c, '${r + 1}', width: 40),
                            for (var c0 = 0; c0 < _cols; c0++) _cell(c, r, c0),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        Positioned(left: 0, right: 0, bottom: 14, child: _BottomBar(kind: 'sheets', state: widget.state)),
      ],
    );
  }

  Widget _corner(AppColors c) => Container(width: 40, height: 28, decoration: BoxDecoration(color: c.card, border: Border.all(color: c.border.withValues(alpha: 0.7), width: 0.6)));

  Widget _headerCell(AppColors c, String label, {required double width}) {
    return Container(
      width: width,
      height: 28,
      decoration: BoxDecoration(color: c.card, border: Border.all(color: c.border.withValues(alpha: 0.7), width: 0.6)),
      alignment: Alignment.center,
      child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.muted)),
    );
  }

  Widget _cell(AppColors c, int r, int c0) {
    final selected = r == _selRow && c0 == _selCol;
    return Container(
      width: 104,
      height: 28,
      decoration: BoxDecoration(
        color: selected ? c.accentSoft.withValues(alpha: 0.5) : c.surface,
        border: Border.all(color: selected ? c.accent.withValues(alpha: 0.6) : c.border.withValues(alpha: 0.6), width: selected ? 1.2 : 0.6),
      ),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _selRow = r;
          _selCol = c0;
        }),
        onDoubleTap: () async {
          final ctl = TextEditingController(text: _cells[r][c0]);
          final val = await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('${_colName(c0)}${r + 1}'),
              content: TextField(controller: ctl, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Save')),
              ],
            ),
          );
          if (val != null && mounted) {
            setState(() {
              _cells[r][c0] = val;
              _selRow = r;
              _selCol = c0;
            });
            _save();
          }
        },
        child: Text(_cells[r][c0], maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: 12, color: c.text)),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Slides
// -----------------------------------------------------------------------------

class _SlidesEditor extends StatefulWidget {
  final AppState state;
  const _SlidesEditor({required this.state});

  @override
  State<_SlidesEditor> createState() => _SlidesEditorState();
}

class _SlidesEditorState extends State<_SlidesEditor> {
  late final TextEditingController _title;
  late final TextEditingController _subtitle;
  int _slide = 0;

  @override
  void initState() {
    super.initState();
    var title = '';
    var subtitle = '';
    try {
      if (widget.state.chatPanelBody.trim().startsWith('{')) {
        final j = jsonDecode(widget.state.chatPanelBody);
        if (j is Map) {
          title = '${j['title'] ?? ''}';
          subtitle = '${j['subtitle'] ?? ''}';
        }
      }
    } catch (_) {}
    _title = TextEditingController(text: title);
    _subtitle = TextEditingController(text: subtitle);
    _title.addListener(_save);
    _subtitle.addListener(_save);
  }

  void _save() {
    widget.state.chatPanelBody = jsonEncode({'title': _title.text, 'subtitle': _subtitle.text});
    if (widget.state.chatPanelTitle == 'Untitled') widget.state.chatPanelTitle = _title.text.trim().isEmpty ? 'Untitled presentation' : _title.text.trim();
  }

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Stack(
      children: [
        Row(
          children: [
            Container(
              width: 88,
              decoration: BoxDecoration(border: Border(right: BorderSide(color: c.border.withValues(alpha: 0.7)))),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                  _thumb(c, 0),
                  const SizedBox(height: 10),
                  _thumb(c, 1),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () => setState(() => _slide = _slide == 0 ? 1 : 0),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 58,
                      height: 34,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), border: Border.all(color: c.border)),
                      alignment: Alignment.center,
                      child: Icon(Icons.add_rounded, size: 17, color: c.muted),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                color: c.isDark ? c.bg : const Color(0xFFEFECE6),
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 18, offset: const Offset(0, 6))],
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 30),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextField(
                            controller: _title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Color(0xFF1F1E1D), fontFamily: 'Georgia'),
                            decoration: InputDecoration(
                              filled: false,
                              border: InputBorder.none,
                              hintText: 'Click to add title',
                              hintStyle: TextStyle(fontSize: 26, fontFamily: 'Georgia', color: const Color(0xFF1F1E1D).withValues(alpha: 0.35)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _subtitle,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 13, color: Color(0xFF6F6A62)),
                            decoration: InputDecoration(
                              filled: false,
                              border: InputBorder.none,
                              hintText: 'Click to add subtitle',
                              hintStyle: TextStyle(fontSize: 13, color: const Color(0xFF6F6A62).withValues(alpha: 0.55)),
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
        ),
        Positioned(left: 0, right: 0, bottom: 14, child: _BottomBar(kind: 'slides', state: widget.state)),
      ],
    );
  }

  Widget _thumb(AppColors c, int index) {
    final active = _slide == index;
    return InkWell(
      onTap: () => setState(() => _slide = index),
      child: Container(
        width: 58,
        height: 34,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: active ? c.accent : c.border, width: active ? 1.6 : 1),
        ),
        alignment: Alignment.center,
        child: Text('${index + 1}', style: TextStyle(fontSize: 9.5, color: const Color(0xFF6F6A62))),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Whiteboard
// -----------------------------------------------------------------------------

class _WhiteboardEditor extends StatefulWidget {
  final AppState state;
  const _WhiteboardEditor({required this.state});

  @override
  State<_WhiteboardEditor> createState() => _WhiteboardEditorState();
}

class _WhiteboardEditorState extends State<_WhiteboardEditor> {
  final List<_Note> _notes = [
    _Note(Offset(36, 36), 'Ideas', Color(0xFFFFE69A)),
    _Note(Offset(200, 74), 'Next steps', Color(0xFFCFE3FA)),
    _Note(Offset(110, 190), 'Questions', Color(0xFFF7D2DD)),
  ];
  int _color = 0;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    const palette = [Color(0xFFFFE69A), Color(0xFFCFE3FA), Color(0xFFF7D2DD), Color(0xFFCFEBD6)];
    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            color: c.isDark ? c.bg : const Color(0xFFF7F5F0),
            child: CustomPaint(painter: _DotGridPainter(color: c.border.withValues(alpha: 0.7))),
          ),
        ),
        Positioned.fill(
          child: Stack(
            children: [
              for (var i = 0; i < _notes.length; i++)
                Positioned(
                  left: _notes[i].pos.dx,
                  top: _notes[i].pos.dy,
                  child: GestureDetector(
                    onPanUpdate: (d) => setState(() {
                      _notes[i] = _Note(_notes[i].pos + d.delta, _notes[i].text, _notes[i].color);
                    }),
                    child: Container(
                      width: 140,
                      height: 104,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _notes[i].color,
                        borderRadius: BorderRadius.circular(3),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 6, offset: const Offset(0, 2))],
                      ),
                      child: TextField(
                        controller: TextEditingController(text: _notes[i].text),
                        maxLines: null,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF3D3527)),
                        decoration: const InputDecoration(filled: false, border: InputBorder.none, isDense: true, contentPadding: EdgeInsets.zero),
                        onChanged: (v) => _notes[i] = _Note(_notes[i].pos, v, _notes[i].color),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Positioned(
          right: 14,
          top: 14,
          child: Row(
            children: [
              for (var i = 0; i < palette.length; i++)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkWell(
                    onTap: () => setState(() => _color = i),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(color: palette[i], shape: BoxShape.circle, border: Border.all(color: _color == i ? c.accent : c.border, width: 2)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Positioned(left: 0, right: 0, bottom: 14, child: _BottomBar(kind: 'whiteboard', state: widget.state)),
      ],
    );
  }
}

class _Note {
  final Offset pos;
  final String text;
  final Color color;
  const _Note(this.pos, this.text, this.color);
}

class _DotGridPainter extends CustomPainter {
  final Color color;
  const _DotGridPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var x = 12.0; x < size.width; x += 16) {
      for (var y = 12.0; y < size.height; y += 16) {
        canvas.drawCircle(Offset(x, y), 1.0, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) => oldDelegate.color != color;
}

// -----------------------------------------------------------------------------
// Design
// -----------------------------------------------------------------------------

class _DesignEditor extends StatefulWidget {
  final AppState state;
  const _DesignEditor({required this.state});

  @override
  State<_DesignEditor> createState() => _DesignEditorState();
}

class _DesignEditorState extends State<_DesignEditor> {
  final TextEditingController _headline = TextEditingController(text: 'Design something people love');
  int _swatch = 0;
  bool _rounded = true;

  static const _swatches = [
    (Color(0xFFD97757), 'Claude clay'),
    (Color(0xFF2F5FA7), 'Ocean'),
    (Color(0xFF2E7D43), 'Meadow'),
    (Color(0xFF5B4B8A), 'Iris'),
    (Color(0xFF1F1E1D), 'Ink'),
  ];

  @override
  void dispose() {
    _headline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final accent = _swatches[_swatch].$1;
    return Stack(
      children: [
        Row(
          children: [
            Container(
              width: 132,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(border: Border(right: BorderSide(color: c.border.withValues(alpha: 0.7)))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Layers', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.muted)),
                  const SizedBox(height: 8),
                  _layer(c, Icons.text_fields_rounded, 'Headline', true),
                  _layer(c, Icons.circle_outlined, 'Shape', false),
                  _layer(c, Icons.crop_square_rounded, 'Background', false),
                ],
              ),
            ),
            Expanded(
              child: Container(
                color: c.isDark ? c.bg : const Color(0xFFEFECE6),
                padding: const EdgeInsets.all(18),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 0.9,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFFBF3E7),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 16, offset: const Offset(0, 5))],
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Stack(
                        children: [
                          Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(_rounded ? 14 : 2)),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextField(
                              controller: _headline,
                              maxLines: 2,
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFamily: 'Georgia', color: Color(0xFF1F1E1D), height: 1.15),
                              decoration: const InputDecoration(filled: false, border: InputBorder.none, isDense: true, contentPadding: EdgeInsets.zero),
                            ),
                          ),
                          Align(
                            alignment: Alignment.bottomLeft,
                            child: Container(
                              height: 30,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(color: const Color(0xFF1F1E1D), borderRadius: BorderRadius.circular(_rounded ? 16 : 3)),
                              alignment: Alignment.center,
                              child: const Text('Get started', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              width: 116,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: c.border.withValues(alpha: 0.7)))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Theme', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.muted)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < _swatches.length; i++)
                        InkWell(
                          onTap: () => setState(() => _swatch = i),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: _swatches[i].$1,
                              shape: BoxShape.circle,
                              border: Border.all(color: _swatch == i ? c.text : Colors.transparent, width: 2),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: Text('Rounded', style: TextStyle(fontSize: 12, color: c.text))),
                      Switch(value: _rounded, onChanged: (v) => setState(() => _rounded = v)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        Positioned(left: 0, right: 0, bottom: 14, child: _BottomBar(kind: 'design', state: widget.state)),
      ],
    );
  }

  Widget _layer(AppColors c, IconData icon, String label, bool selected) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      decoration: BoxDecoration(color: selected ? c.card : Colors.transparent, borderRadius: BorderRadius.circular(7)),
      child: Row(
        children: [
          Icon(icon, size: 14, color: selected ? c.text : c.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.text : c.muted))),
        ],
      ),
    );
  }
}
