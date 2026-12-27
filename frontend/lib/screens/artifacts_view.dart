import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/artifact_code_view.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart';

enum _ArtifactTab { derived, saved, apps }

class _ArtifactEntry {
  final String id;
  final bool isSaved;
  final String title;
  final String language;
  final String code;
  final String? conversationId;
  final String? messageId;
  final String conversationTitle;
  final String createdAt;

  const _ArtifactEntry({
    required this.id,
    required this.isSaved,
    required this.title,
    required this.language,
    required this.code,
    required this.conversationId,
    required this.messageId,
    required this.conversationTitle,
    required this.createdAt,
  });
}

class ArtifactsView extends StatefulWidget {
  const ArtifactsView({super.key});

  @override
  State<ArtifactsView> createState() => _ArtifactsViewState();
}

class _ArtifactsViewState extends State<ArtifactsView> {
  _ArtifactTab _tab = _ArtifactTab.derived;
  String? _selectedId;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _findController = TextEditingController();
  final ScrollController _codeController = ScrollController();

  bool _wrap = true;
  bool _showFind = false;
  bool _filterMatchesOnly = false;
  bool _markdownSource = false;
  int _findActiveIndex = 0;
  bool _loading = false;
  bool _saving = false;
  bool _didInit = false;

  /// Local-only app markers: saved artifact id -> standalone app name.
  final Map<String, String> _installedApps = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInit) return;
    _didInit = true;
    final state = AppScope.of(context, listen: false);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await state.loadSavedArtifacts();
      } catch (e) {
        if (mounted) showToast(context, 'Could not load saved artifacts: $e', error: true);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _findController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  List<_ArtifactEntry> _entriesFor(AppState state, _ArtifactTab tab) {
    if (tab == _ArtifactTab.derived) {
      return state.artifacts
          .map((a) => _ArtifactEntry(
                id: a.id,
                isSaved: false,
                title: a.title.trim().isEmpty ? 'Untitled artifact' : a.title,
                language: a.language,
                code: a.code,
                conversationId: a.conversationId.isEmpty ? null : a.conversationId,
                messageId: a.messageId.isEmpty ? null : a.messageId,
                conversationTitle: a.conversationTitle,
                createdAt: a.createdAt,
              ))
          .toList();
    }
    final conversationTitles = <String, String>{
      for (final conv in state.conversations) conv.id: conv.title,
    };
    final saved = state.savedArtifacts.where((s) {
      if (tab == _ArtifactTab.apps) return _installedApps.containsKey(s.id);
      return true;
    });
    return saved
        .map((s) => _ArtifactEntry(
              id: s.id,
              isSaved: true,
              title: s.title.trim().isEmpty ? 'Untitled artifact' : s.title,
              language: s.language,
              code: s.code,
              conversationId: s.conversationId,
              messageId: s.messageId,
              conversationTitle: s.conversationId == null ? '' : (conversationTitles[s.conversationId] ?? ''),
              createdAt: s.createdAt,
            ))
        .toList();
  }

  List<_ArtifactEntry> _filterEntries(List<_ArtifactEntry> entries) {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries.where((a) {
      return a.title.toLowerCase().contains(q) ||
          a.language.toLowerCase().contains(q) ||
          a.code.toLowerCase().contains(q) ||
          a.conversationTitle.toLowerCase().contains(q);
    }).toList();
  }

  void _setTab(_ArtifactTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _selectedId = null;
      _searchController.clear();
      _findController.clear();
      _showFind = false;
      _filterMatchesOnly = false;
      _markdownSource = false;
      _findActiveIndex = 0;
    });
    _scrollToTop();
  }

  void _select(String? id) {
    if (_selectedId == id) return;
    setState(() {
      _selectedId = id;
      _findController.clear();
      _showFind = false;
      _filterMatchesOnly = false;
      _markdownSource = false;
      _findActiveIndex = 0;
    });
    _scrollToTop();
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_codeController.hasClients) _codeController.jumpTo(0);
    });
  }

  void _scrollToFraction(double fraction) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_codeController.hasClients) return;
      final pos = _codeController.position;
      final f = fraction.clamp(0.0, 1.0).toDouble();
      _codeController.animateTo(
        pos.maxScrollExtent * f,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _refresh(AppState state) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      if (_tab == _ArtifactTab.derived) {
        await state.loadArtifacts();
      } else {
        await state.loadSavedArtifacts();
      }
      if (mounted) showToast(context, 'Artifacts refreshed');
    } catch (e) {
      if (mounted) showToast(context, 'Refresh failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveDerived(AppState state, _ArtifactEntry a) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await state.saveArtifact(
        title: a.title,
        language: a.language,
        code: a.code,
        conversationId: a.conversationId,
        messageId: a.messageId,
      );
      if (!mounted) return;
      showToast(context, 'Saved to Saved artifacts');
    } catch (e) {
      if (mounted) showToast(context, 'Could not save artifact: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openInBrowser(AppState state, _ArtifactEntry a) async {
    try {
      final result = await state.openArtifact(title: a.title, language: a.language, code: a.code);
      if (!mounted) return;
      final opened = result['opened'] == true;
      if (opened) {
        showToast(context, 'Opened in default browser');
      } else {
        final path = '${result['path'] ?? ''}';
        await _showPathDialog(
          context,
          title: 'Preview ready',
          message: 'Your browser could not be launched automatically. Open this file in a browser manually:',
          path: path,
        );
      }
    } catch (e) {
      if (mounted) showToast(context, 'Could not open artifact: $e', error: true);
    }
  }

  Future<void> _exportEntry(AppState state, _ArtifactEntry a) async {
    try {
      final result = await state.exportArtifact(title: a.title, language: a.language, code: a.code);
      if (!mounted) return;
      final path = '${result['path'] ?? ''}';
      final filename = '${result['filename'] ?? ''}';
      await _showPathDialog(
        context,
        title: 'Artifact exported',
        message: filename.isEmpty ? 'Saved to:' : 'Saved as $filename:',
        path: path,
      );
    } catch (e) {
      if (mounted) showToast(context, 'Export failed: $e', error: true);
    }
  }

  Future<void> _showPathDialog(BuildContext context, {required String title, required String message, required String path}) async {
    final c = AppColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: TextStyle(fontSize: 13.5, color: c.muted)),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
                child: SelectableText(
                  path.isEmpty ? '(no path returned)' : path,
                  style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.2, color: c.text),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (path.isNotEmpty)
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: path));
                showToast(ctx, 'Path copied');
              },
              icon: const Icon(Icons.content_copy_rounded, size: 15),
              label: const Text('Copy path'),
            ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _openChat(AppState state, _ArtifactEntry a) async {
    final id = a.conversationId;
    if (id == null || id.isEmpty) return;
    await state.openConversation(id);
    if (!mounted) return;
    if (state.chatError != null) showToast(context, state.chatError!, error: true);
  }

  Future<void> _deleteSaved(AppState state, _ArtifactEntry a) async {
    final c = AppColors.of(context);
    final wasInstalled = _installedApps.containsKey(a.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete saved artifact?'),
        content: Text(
          'Delete "${a.title}" from your saved artifacts? This cannot be undone.'
          '${wasInstalled ? ' The installed app shortcut will also be removed.' : ''}',
        ),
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
    if (ok != true) return;
    try {
      await state.deleteSavedArtifact(a.id);
      if (!mounted) return;
      setState(() {
        _installedApps.remove(a.id);
        if (_selectedId == a.id) _selectedId = null;
      });
      showToast(context, 'Saved artifact deleted');
    } catch (e) {
      if (mounted) showToast(context, 'Delete failed: $e', error: true);
    }
  }

  Future<void> _installApp(_ArtifactEntry a) async {
    final nameCtl = TextEditingController(text: a.title);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: const Text('Install as App'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Give this standalone artifact app a name. It will appear under Artifact apps for quick launch.',
                  style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtl,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'App name', hintText: 'e.g. Landing page preview'),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: c.muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Artifact apps are stored locally for this session only. Launching the app opens the artifact rendered in your default browser.',
                          style: TextStyle(fontSize: 12.2, color: c.muted, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final n = nameCtl.text.trim();
                if (n.isEmpty) {
                  showToast(ctx, 'App name is required', error: true);
                  return;
                }
                Navigator.pop(ctx, n);
              },
              child: const Text('Install'),
            ),
          ],
        );
      },
    );
    if (name == null || !mounted) return;
    setState(() => _installedApps[a.id] = name);
    showToast(context, 'Installed "$name" as an artifact app');
  }

  void _uninstallApp(_ArtifactEntry a) {
    final name = _installedApps[a.id] ?? a.title;
    setState(() {
      _installedApps.remove(a.id);
      if (_tab == _ArtifactTab.apps) _selectedId = null;
    });
    showToast(context, 'Uninstalled "$name"');
  }

  void _toggleFind(_ArtifactEntry a, bool isMarkdown) {
    setState(() {
      if (!_showFind) {
        _showFind = true;
        if (isMarkdown) _markdownSource = true;
      } else {
        _showFind = false;
        _filterMatchesOnly = false;
        _findActiveIndex = 0;
      }
    });
  }

  void _stepMatch(List<int> matchingLines, int delta, int totalLines) {
    if (matchingLines.isEmpty) return;
    final total = matchingLines.length;
    final current = math.min(math.max(_findActiveIndex, 0), total - 1);
    final next = delta > 0 ? (current + 1) % total : (current - 1 + total) % total;
    setState(() => _findActiveIndex = next);
    if (_filterMatchesOnly) {
      final fraction = total <= 1 ? 0.0 : next / (total - 1);
      _scrollToFraction(fraction);
    } else {
      final lineIndex = matchingLines[next];
      final fraction = totalLines <= 1 ? 0.0 : lineIndex / (totalLines - 1);
      _scrollToFraction(fraction);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final entries = _entriesFor(state, _tab);
    final filtered = _filterEntries(entries);

    return Column(
      children: [
        SectionHeader(
          title: 'Artifacts',
          subtitle: 'Browse code blocks extracted from chats, saved snippets, and installed artifact apps.',
          actions: [
            OutlinedButton.icon(
              onPressed: _loading ? null : () => _refresh(state),
              icon: _loading
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.muted),
                    )
                  : const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _TabSwitcher(
                current: _tab,
                onChanged: _setTab,
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 720;

              if (entries.isEmpty) {
                return _emptyForTab(state);
              }

              if (compact) {
                final compactSelected = _selectedId == null
                    ? null
                    : entries.where((e) => e.id == _selectedId).firstOrNull;
                if (compactSelected == null) {
                  return _listPane(
                    context,
                    c,
                    filtered,
                    selectedId: null,
                    compact: true,
                    onSelect: (a) => _select(a.id),
                  );
                }
                return _previewPane(context, state, c, compactSelected, compact: true);
              }

              final selected = filtered.where((e) => e.id == _selectedId).firstOrNull ??
                  (filtered.isNotEmpty ? filtered.first : null);

              return Row(
                children: [
                  SizedBox(
                    width: 310,
                    child: _listPane(
                      context,
                      c,
                      filtered,
                      selectedId: selected?.id,
                      compact: false,
                      onSelect: (a) => _select(a.id),
                    ),
                  ),
                  Expanded(
                    child: selected == null
                        ? _noMatchesState(c)
                        : _previewPane(context, state, c, selected, compact: false),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _emptyForTab(AppState state) {
    switch (_tab) {
      case _ArtifactTab.derived:
        return EmptyState(
          icon: Icons.widgets_outlined,
          title: 'No derived artifacts yet',
          message: 'When Claude responds with a fenced code block (HTML, SVG, code, Markdown, and more), it is collected here automatically.',
          action: FilledButton.icon(
            onPressed: () {
              state.setSection('chat');
              state.startNewChat();
            },
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
            label: const Text('Start a chat'),
          ),
        );
      case _ArtifactTab.saved:
        return EmptyState(
          icon: Icons.bookmark_border_rounded,
          title: 'No saved artifacts',
          message: 'Save an artifact from the Derived tab to keep a copy here, ready to export or turn into an app.',
          action: FilledButton.icon(
            onPressed: () => _setTab(_ArtifactTab.derived),
            icon: const Icon(Icons.widgets_outlined, size: 16),
            label: const Text('Browse derived artifacts'),
          ),
        );
      case _ArtifactTab.apps:
        return EmptyState(
          icon: Icons.apps_outlined,
          title: 'No artifact apps installed',
          message: 'Install a saved artifact as an app to create a local shortcut that launches it in your default browser.',
          action: FilledButton.icon(
            onPressed: () => _setTab(_ArtifactTab.saved),
            icon: const Icon(Icons.bookmark_border_rounded, size: 16),
            label: const Text('Browse saved artifacts'),
          ),
        );
    }
  }

  Widget _noMatchesState(AppColors c) {
    return EmptyState(
      icon: Icons.search_off_rounded,
      title: 'No matching artifacts',
      message: _searchController.text.trim().isEmpty
          ? 'Select an artifact from the list to preview it.'
          : 'No artifacts match "${_searchController.text.trim()}". Try a different search term.',
      action: _searchController.text.trim().isEmpty
          ? null
          : TextButton(
              onPressed: () {
                _searchController.clear();
                setState(() {});
              },
              child: const Text('Clear search'),
            ),
    );
  }

  Widget _listPane(
    BuildContext context,
    AppColors c,
    List<_ArtifactEntry> filtered, {
    required String? selectedId,
    required bool compact,
    required ValueChanged<_ArtifactEntry> onSelect,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: compact ? null : Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Search artifacts…',
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: c.faint),
                prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'No artifacts match "${_searchController.text.trim()}".',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final a = filtered[index];
                      return _listTile(
                        context,
                        c,
                        a,
                        active: selectedId == a.id,
                        onTap: () => onSelect(a),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _listTile(BuildContext context, AppColors c, _ArtifactEntry a, {required bool active, required VoidCallback onTap}) {
    final appName = _installedApps[a.id];
    final displayTitle = (_tab == _ArtifactTab.apps && appName != null && appName.isNotEmpty) ? appName : a.title;
    final langLabel = _languageLabel(a.language);
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: active ? c.cardHover : (hovering ? c.card : Colors.transparent),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: active ? c.accent.withValues(alpha: 0.4) : Colors.transparent),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
              alignment: Alignment.center,
              child: Icon(_iconFor(a.language), size: 15, color: c.accent),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
                        ),
                      ),
                      if (_installedApps.containsKey(a.id))
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(Icons.apps_rounded, size: 13, color: c.accent),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Pill(langLabel, color: c.accent, background: c.accentSoft, fontSize: 10.5),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          a.conversationTitle.isEmpty ? (a.isSaved ? 'Saved artifact' : 'From chat') : a.conversationTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.muted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    relativeTime(a.createdAt),
                    style: TextStyle(fontSize: 10.8, color: c.faint),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewPane(BuildContext context, AppState state, AppColors c, _ArtifactEntry a, {required bool compact}) {
    final isMarkdown = _isMarkdown(a.language);
    final isHtml = _isHtml(a.language);
    final isSvg = a.language.toLowerCase() == 'svg';
    final showCode = !isMarkdown || _markdownSource;
    final query = showCode ? _findController.text : '';
    final matchingLines = showCode ? artifactMatchingLines(a.code, query) : const <int>[];
    final occurrences = showCode ? artifactMatchCount(a.code, query) : 0;
    final totalLines = a.code.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n').length;
    int? activeLine;
    if (matchingLines.isNotEmpty) {
      final idx = math.min(math.max(_findActiveIndex, 0), matchingLines.length - 1);
      activeLine = matchingLines[idx];
    }
    final langLabel = _languageLabel(a.language);
    final canChat = a.conversationId != null && a.conversationId!.isNotEmpty;
    final isAppInstalled = _installedApps.containsKey(a.id);
    final appName = _installedApps[a.id];

    final metaParts = <String>[
      '$totalLines line${totalLines == 1 ? '' : 's'}',
      formatDate(a.createdAt),
      if (a.conversationTitle.isNotEmpty) 'from "${a.conversationTitle}"',
      if (a.isSaved) 'saved ${relativeTime(a.createdAt)}',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (compact)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        tooltip: 'Back to artifacts',
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        onPressed: () => _select(null),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (_tab == _ArtifactTab.apps && appName != null && appName.isNotEmpty) ? appName : a.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text),
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Pill(langLabel, color: c.accent, background: c.accentSoft, fontSize: 11),
                            if (a.isSaved) Pill('Saved', color: c.success, icon: Icons.bookmark_rounded, fontSize: 11),
                            if (isAppInstalled) Pill(appName ?? 'Installed app', color: c.accent, icon: Icons.apps_rounded, fontSize: 11),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.2, color: c.muted, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _buildActions(
                  context,
                  state,
                  c,
                  a,
                  isMarkdown: isMarkdown,
                  isAppInstalled: isAppInstalled,
                  canChat: canChat,
                ),
              ),
            ],
          ),
        ),
        if (_showFind && showCode)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            child: _findBar(c, matchingLines, occurrences, totalLines),
          ),
        if (_tab == _ArtifactTab.apps)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            child: _appsNote(c),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
            child: _previewBody(
              context,
              state,
              c,
              a,
              isMarkdown: isMarkdown,
              isHtml: isHtml,
              isSvg: isSvg,
              showCode: showCode,
              activeLine: activeLine,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildActions(
    BuildContext context,
    AppState state,
    AppColors c,
    _ArtifactEntry a, {
    required bool isMarkdown,
    required bool isAppInstalled,
    required bool canChat,
  }) {
    return [
      OutlinedButton.icon(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: a.code));
          showToast(context, 'Artifact copied');
        },
        icon: const Icon(Icons.content_copy_rounded, size: 15),
        label: const Text('Copy'),
      ),
      if (!a.isSaved)
        FilledButton.icon(
          onPressed: _saving ? null : () => _saveDerived(state, a),
          icon: const Icon(Icons.bookmark_add_outlined, size: 15),
          label: Text(_saving ? 'Saving…' : 'Save'),
        ),
      OutlinedButton.icon(
        onPressed: () => _openInBrowser(state, a),
        icon: const Icon(Icons.open_in_browser_rounded, size: 15),
        label: const Text('Open in browser'),
      ),
      OutlinedButton.icon(
        onPressed: () => _exportEntry(state, a),
        icon: const Icon(Icons.download_rounded, size: 15),
        label: const Text('Export'),
      ),
      OutlinedButton.icon(
        onPressed: () => _toggleFind(a, isMarkdown),
        style: _showFind
            ? OutlinedButton.styleFrom(
                backgroundColor: c.accentSoft,
                foregroundColor: c.accent,
                side: BorderSide(color: c.accent.withValues(alpha: 0.4)),
              )
            : null,
        icon: const Icon(Icons.search_rounded, size: 15),
        label: const Text('Find'),
      ),
      OutlinedButton.icon(
        onPressed: () => setState(() => _wrap = !_wrap),
        style: _wrap
            ? OutlinedButton.styleFrom(
                backgroundColor: c.accentSoft,
                foregroundColor: c.accent,
                side: BorderSide(color: c.accent.withValues(alpha: 0.4)),
              )
            : null,
        icon: const Icon(Icons.wrap_text_rounded, size: 15),
        label: const Text('Wrap'),
      ),
      if (isMarkdown)
        OutlinedButton.icon(
          onPressed: () => setState(() {
            _markdownSource = !_markdownSource;
            if (!_markdownSource) {
              _showFind = false;
              _filterMatchesOnly = false;
              _findActiveIndex = 0;
            }
          }),
          icon: Icon(_markdownSource ? Icons.visibility_outlined : Icons.code_rounded, size: 15),
          label: Text(_markdownSource ? 'Preview' : 'Source'),
        ),
      if (canChat)
        OutlinedButton.icon(
          onPressed: () => _openChat(state, a),
          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
          label: const Text('Open chat'),
        ),
      if (a.isSaved && _tab == _ArtifactTab.apps)
        FilledButton.icon(
          onPressed: () => _openInBrowser(state, a),
          icon: const Icon(Icons.play_arrow_rounded, size: 16),
          label: const Text('Run'),
        ),
      if (a.isSaved && !isAppInstalled)
        OutlinedButton.icon(
          onPressed: () => _installApp(a),
          icon: const Icon(Icons.apps_rounded, size: 15),
          label: const Text('Install as App'),
        ),
      if (a.isSaved && isAppInstalled)
        OutlinedButton.icon(
          onPressed: () => _uninstallApp(a),
          icon: const Icon(Icons.remove_circle_outline_rounded, size: 15),
          label: const Text('Uninstall'),
        ),
      if (a.isSaved)
        OutlinedButton.icon(
          onPressed: () => _deleteSaved(state, a),
          style: OutlinedButton.styleFrom(
            foregroundColor: c.danger,
            side: BorderSide(color: c.danger.withValues(alpha: 0.4)),
          ),
          icon: const Icon(Icons.delete_outline_rounded, size: 15),
          label: const Text('Delete'),
        ),
    ];
  }

  Widget _findBar(AppColors c, List<int> matchingLines, int occurrences, int totalLines) {
    final query = _findController.text.trim();
    final summary = query.isEmpty
        ? 'Type to find matches'
        : occurrences == 0
            ? 'No matches'
            : '$occurrences match${occurrences == 1 ? '' : 'es'} in ${matchingLines.length} line${matchingLines.length == 1 ? '' : 's'}';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(11), border: Border.all(color: c.border)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _findController,
                  autofocus: true,
                  onChanged: (_) => setState(() => _findActiveIndex = 0),
                  decoration: InputDecoration(
                    hintText: 'Find in artifact…',
                    prefixIcon: Icon(Icons.search_rounded, size: 17, color: c.faint),
                    prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Previous match',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 19),
                onPressed: matchingLines.isEmpty ? null : () => _stepMatch(matchingLines, -1, totalLines),
              ),
              IconButton(
                tooltip: 'Next match',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
                onPressed: matchingLines.isEmpty ? null : () => _stepMatch(matchingLines, 1, totalLines),
              ),
              IconButton(
                tooltip: 'Close find',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() {
                  _showFind = false;
                  _filterMatchesOnly = false;
                  _findActiveIndex = 0;
                }),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  summary,
                  style: TextStyle(
                    fontSize: 11.8,
                    color: query.isNotEmpty && occurrences == 0 ? c.danger : c.muted,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: query.isEmpty
                    ? null
                    : () => setState(() {
                          _filterMatchesOnly = !_filterMatchesOnly;
                          _findActiveIndex = 0;
                        }),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  foregroundColor: _filterMatchesOnly ? c.accent : c.muted,
                  backgroundColor: _filterMatchesOnly ? c.accentSoft : null,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(_filterMatchesOnly ? Icons.filter_alt_rounded : Icons.filter_alt_outlined, size: 15),
                label: Text(_filterMatchesOnly ? 'Showing matches' : 'Only matches', style: const TextStyle(fontSize: 11.8)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _appsNote(AppColors c) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.accentSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: c.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Artifact apps are local shortcuts for this session. They are not installed system-wide; launching an app opens the artifact in your default browser.',
              style: TextStyle(fontSize: 12, color: c.text, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewBody(
    BuildContext context,
    AppState state,
    AppColors c,
    _ArtifactEntry a, {
    required bool isMarkdown,
    required bool isHtml,
    required bool isSvg,
    required bool showCode,
    required int? activeLine,
  }) {
    if (isMarkdown && !_markdownSource) {
      return Container(
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(13), border: Border.all(color: c.border)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: SizedBox(width: double.infinity, child: MarkdownView(a.code)),
        ),
      );
    }

    final codeContainer = Container(
      decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(13), border: Border.all(color: c.border)),
      clipBehavior: Clip.antiAlias,
      child: ArtifactCodeView(
        code: a.code,
        language: a.language,
        wrap: _wrap,
        findQuery: _showFind ? _findController.text : '',
        filterOnlyMatches: _filterMatchesOnly,
        activeMatchLine: _showFind ? activeLine : null,
        controller: _codeController,
      ),
    );

    if (!showCode) return codeContainer;

    if (isHtml || isSvg) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _browserPreviewCard(context, state, c, a, isSvg: isSvg),
          const SizedBox(height: 12),
          Expanded(child: codeContainer),
        ],
      );
    }
    return codeContainer;
  }

  Widget _browserPreviewCard(BuildContext context, AppState state, AppColors c, _ArtifactEntry a, {required bool isSvg}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: Icon(isSvg ? Icons.image_outlined : Icons.language_rounded, size: 18, color: c.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSvg ? 'SVG graphic preview' : 'HTML preview',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Flutter desktop cannot render ${isSvg ? 'SVG' : 'HTML'} inline here. Open it in your default browser to view the rendered result, or inspect the source below.',
                      style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () => _openInBrowser(state, a),
              icon: const Icon(Icons.open_in_new_rounded, size: 15),
              label: Text(isSvg ? 'Open rendered SVG in browser' : 'Open rendered in browser'),
            ),
          ),
        ],
      ),
    );
  }

  String _languageLabel(String lang) => lang.trim().isEmpty ? 'code' : lang.trim();

  static bool _isMarkdown(String lang) {
    final l = lang.toLowerCase();
    return l == 'markdown' || l == 'md';
  }

  static bool _isHtml(String lang) {
    final l = lang.toLowerCase();
    return l == 'html' || l == 'htm';
  }

  IconData _iconFor(String lang) {
    final l = lang.toLowerCase();
    if (l == 'html' || l == 'xml' || l == 'svg') return Icons.language_rounded;
    if (l == 'dart' || l == 'rust' || l == 'python' || l == 'js' || l == 'ts' || l == 'javascript' || l == 'typescript') return Icons.code_rounded;
    if (l == 'markdown' || l == 'md' || l == 'txt') return Icons.article_outlined;
    if (l == 'json' || l == 'yaml' || l == 'yml' || l == 'toml') return Icons.data_object_rounded;
    if (l == 'sql') return Icons.storage_rounded;
    if (l == 'bash' || l == 'sh' || l == 'shell') return Icons.terminal_rounded;
    if (l == 'css' || l == 'scss') return Icons.palette_outlined;
    return Icons.widgets_outlined;
  }
}

class _TabSwitcher extends StatelessWidget {
  final _ArtifactTab current;
  final ValueChanged<_ArtifactTab> onChanged;

  const _TabSwitcher({required this.current, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _tab(context, c, _ArtifactTab.derived, 'Derived', Icons.widgets_outlined),
          _tab(context, c, _ArtifactTab.saved, 'Saved', Icons.bookmark_border_rounded),
          _tab(context, c, _ArtifactTab.apps, 'Artifact apps', Icons.apps_outlined),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, AppColors c, _ArtifactTab tab, String label, IconData icon) {
    final active = current == tab;
    return HoverBuilder(
      onTap: () => onChanged(tab),
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active ? c.accentSoft : (hovering ? c.card : Colors.transparent),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? c.accent : c.muted),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? c.accent : c.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
