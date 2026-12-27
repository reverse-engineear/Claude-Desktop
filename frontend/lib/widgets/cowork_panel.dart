import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';
import 'composer.dart' show pickWorkspace;
import 'markdown_view.dart' show MarkdownView, kMonoFallback;

/// Right-hand Cowork session panel: a live progress checklist, the artifacts
/// produced by the session, follow-up prompts and a compact folder listing for
/// the selected workspace.
class CoworkPanel extends StatefulWidget {
  const CoworkPanel({super.key});

  @override
  State<CoworkPanel> createState() => _CoworkPanelState();
}

enum _StepState { done, active, upcoming }

class _ProgressStep {
  final String title;
  final String subtitle;
  final _StepState state;

  const _ProgressStep(this.title, this.subtitle, this.state);
}

class _ArtifactItem {
  final String title;
  final String language;
  final String code;

  const _ArtifactItem(this.title, this.language, this.code);
}

class _FollowUpOption {
  final String title;
  final String subtitle;
  final String prompt;
  final String shortcut;

  const _FollowUpOption(this.title, this.subtitle, this.prompt, this.shortcut);
}

const List<_FollowUpOption> _kFollowUpOptions = [
  _FollowUpOption(
    'Quick summary',
    'Key points and action items',
    'Give me a quick summary of the key points and action items.',
    '1',
  ),
  _FollowUpOption(
    'Detailed notes',
    'Full breakdown with context',
    'Give me detailed notes with a full breakdown and context.',
    '2',
  ),
  _FollowUpOption(
    'Just the action items',
    'To-dos only, nothing else',
    'Give me just the action items and to-dos, nothing else.',
    '3',
  ),
];

class _CoworkPanelState extends State<CoworkPanel> {
  final TextEditingController _followUpController = TextEditingController();

  bool _progressExpanded = true;
  bool _artifactsExpanded = true;
  bool _folderExpanded = true;
  bool _followUpSkipped = false;

  String _treePath = '';
  String? _lastConversationId;
  Map<String, dynamic>? _tree;
  bool _treeLoading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final path = state.workspacePath.trim();
    if (path != _treePath) {
      _treePath = path;
      _tree = null;
      _treeLoading = path.isNotEmpty;
      if (path.isNotEmpty) unawaited(_loadTree(state, path));
    }
    final conversationId = state.activeConversation?.id;
    if (conversationId != _lastConversationId) {
      _lastConversationId = conversationId;
      _followUpSkipped = false;
    }
  }

  @override
  void dispose() {
    _followUpController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Data helpers
  // ---------------------------------------------------------------------------

  Future<void> _loadTree(AppState state, String path) async {
    try {
      final result = await state.fsTree(path);
      if (!mounted || _treePath != path) return;
      setState(() {
        _tree = result;
        _treeLoading = false;
      });
    } catch (_) {
      if (!mounted || _treePath != path) return;
      setState(() {
        _tree = null;
        _treeLoading = false;
      });
    }
  }

  List<Map<String, dynamic>> _treeEntries() {
    final children = _tree?['children'];
    if (children is! List) return const [];
    return children.whereType<Map>().take(6).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  int _treeTotal() {
    final children = _tree?['children'];
    return children is List ? children.length : 0;
  }

  String _basename(String path) {
    final parts = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return path;
    return parts.last;
  }

  List<_ArtifactItem> _collectArtifacts(AppState state) {
    final items = <_ArtifactItem>[];
    final seenTitles = <String>{};

    void add(String title, String language, String code) {
      final clean = title.trim().isEmpty ? 'Untitled artifact' : title.trim();
      if (!seenTitles.add(clean.toLowerCase())) return;
      items.add(_ArtifactItem(clean, language, code));
    }

    final conversationId = state.activeConversation?.id;
    final List<Artifact> derived = state.artifacts
        .where((a) => conversationId != null && a.conversationId == conversationId)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (derived.isNotEmpty) {
      for (final artifact in derived.take(4)) {
        add(artifact.title, artifact.language, artifact.code);
      }
    } else {
      final recent = [...state.artifacts]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      for (final artifact in recent.take(4)) {
        add(artifact.title, artifact.language, artifact.code);
      }
    }

    final List<SavedArtifact> saved = [...state.savedArtifacts]..sort((a, b) {
        final aTime = a.updatedAt.isNotEmpty ? a.updatedAt : a.createdAt;
        final bTime = b.updatedAt.isNotEmpty ? b.updatedAt : b.createdAt;
        return bTime.compareTo(aTime);
      });
    var savedAdded = 0;
    for (final artifact in saved) {
      if (savedAdded >= 4) break;
      final before = items.length;
      add(artifact.title, artifact.language, artifact.code);
      if (items.length > before) savedAdded++;
    }
    return items;
  }

  List<_ProgressStep> _progressSteps(AppState state, List<_ArtifactItem> artifacts, (int, int) stats) {
    final messages = state.messages;
    final working = state.sending || state.live.active;
    final (toolUses, fileEdits) = stats;
    final userTurns = messages.where((m) => m.role == 'user').length;
    final hasAssistant = messages.any(
      (m) => m.role == 'assistant' && m.blocks.any((b) => b.type == 'text' && (b.text ?? '').trim().isNotEmpty),
    );
    final last = messages.isNotEmpty ? messages.last : null;
    final lastIsAssistant = last != null && last.role == 'assistant';

    var toolResults = 0;
    for (final message in messages) {
      for (final block in message.blocks) {
        if (block.type == 'tool_result') toolResults++;
      }
    }
    for (final block in state.live.blocks) {
      if (block.kind == 'tool_result') toolResults++;
    }

    final completed = hasAssistant && lastIsAssistant && !working;
    final understood = state.sending || state.live.active || messages.isNotEmpty;
    final hasFiles = artifacts.isNotEmpty || _treeEntries().isNotEmpty;
    final gathered = toolUses > 0 || toolResults > 0 || hasFiles || completed;
    final flags = <bool>[understood, gathered, completed, completed];
    final activeIndex = flags.indexOf(false);
    final highlightActive = working || userTurns > 0;

    final gatherParts = <String>[
      if (toolUses > 0) _plural(toolUses, 'tool call'),
      if (fileEdits > 0) _plural(fileEdits, 'file edit'),
      if (artifacts.isNotEmpty) _plural(artifacts.length, 'artifact'),
    ];

    final titles = <String>['Understand the request', 'Gather context', 'Complete the task', 'Review results'];
    final subtitles = <String>[
      understood ? (userTurns > 0 ? '${_plural(userTurns, 'message')} received' : 'Request received') : 'Waiting for your request',
      gathered
          ? (gatherParts.isNotEmpty ? gatherParts.join(' · ') : (hasFiles ? 'Workspace files loaded' : 'Context gathered'))
          : (working ? 'Looking through files and tools' : 'Reading files and context'),
      completed ? 'Response ready' : (working ? 'Working on task…' : 'Waiting for the response'),
      completed ? 'Results are ready to review' : 'Review the final output',
    ];

    return [
      for (var i = 0; i < titles.length; i++)
        _ProgressStep(
          titles[i],
          subtitles[i],
          flags[i] ? _StepState.done : (i == activeIndex && highlightActive ? _StepState.active : _StepState.upcoming),
        ),
    ];
  }

  (int, int) _toolStats(AppState state) {
    var toolUses = 0;
    var fileEdits = 0;
    for (final message in state.messages) {
      for (final block in message.blocks) {
        if (block.type == 'tool_use') {
          toolUses++;
          if (_isFileEditTool(block.name)) fileEdits++;
        }
      }
    }
    for (final block in state.live.blocks) {
      if (block.kind == 'tool_use') {
        toolUses++;
        if (_isFileEditTool(block.toolName)) fileEdits++;
      }
    }
    return (toolUses, fileEdits);
  }

  bool _isFileEditTool(String? name) {
    final n = (name ?? '').toLowerCase();
    if (n.isEmpty) return false;
    return n.contains('write') ||
        n.contains('edit') ||
        n.contains('create') ||
        n.contains('patch') ||
        n.contains('replace') ||
        n.contains('save') ||
        n.contains('mkdir');
  }

  String _plural(int count, String singular) => '$count $singular${count == 1 ? '' : 's'}';

  IconData _artifactIcon(String language, String title) {
    final lang = language.trim().toLowerCase();
    final name = title.trim().toLowerCase();
    final ext = name.contains('.') ? name.split('.').last : '';
    final words = '$lang $name';
    final isDeck = lang == 'pptx' ||
        lang == 'ppt' ||
        lang == 'key' ||
        ext == 'pptx' ||
        ext == 'ppt' ||
        ext == 'key' ||
        ['slide', 'slides', 'deck', 'presentation', 'powerpoint', 'keynote'].any(words.contains);
    if (isDeck) return Icons.slideshow_outlined;
    final isTable = lang == 'csv' ||
        lang == 'tsv' ||
        lang == 'sql' ||
        lang == 'xlsx' ||
        lang == 'xls' ||
        ext == 'csv' ||
        ext == 'tsv' ||
        ext == 'xlsx' ||
        ext == 'xls' ||
        ['spreadsheet', 'sheet', 'table'].any(words.contains);
    if (isTable) return Icons.table_chart_outlined;
    final isArticle = lang == 'markdown' ||
        lang == 'md' ||
        lang == 'mdx' ||
        lang == 'txt' ||
        lang == 'text' ||
        lang == 'pdf' ||
        lang == 'doc' ||
        lang == 'docx' ||
        ext == 'md' ||
        ext == 'markdown' ||
        ext == 'txt' ||
        ext == 'pdf' ||
        ext == 'doc' ||
        ext == 'docx';
    if (isArticle) return Icons.article_outlined;
    return Icons.description_outlined;
  }

  String _languageLabel(String language) {
    final lang = language.trim();
    if (lang.isEmpty) return 'Text';
    return '${lang[0].toUpperCase()}${lang.substring(1)}';
  }

  bool _isMarkdown(String language, String title) {
    final lang = language.trim().toLowerCase();
    if (lang == 'markdown' || lang == 'md' || lang == 'mdx' || lang == 'gfm') return true;
    final name = title.trim().toLowerCase();
    return name.endsWith('.md') || name.endsWith('.markdown') || name.endsWith('.mdx');
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _chooseFolder(BuildContext context, AppState state) async {
    await pickWorkspace(context, state);
    if (!mounted) return;
    if (state.workspacePath.trim().isNotEmpty) {
      unawaited(state.syncActiveConversationOptions());
    }
  }

  Future<void> _sendFollowUp(AppState state, String raw) async {
    final text = raw.trim();
    if (text.isEmpty || state.sending) return;
    if (_followUpController.text.trim() == text) _followUpController.clear();
    if (mounted) setState(() => _followUpSkipped = false);
    await state.sendMessage(text);
    if (!mounted) return;
    final error = state.chatError;
    if (error != null && error.isNotEmpty) showToast(context, error, error: true);
  }

  Future<void> _showArtifactPreview(BuildContext context, AppState state, _ArtifactItem item) async {
    final markdown = _isMarkdown(item.language, item.title);
    final openInArtifacts = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final dc = AppColors.of(dialogContext);
        return AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 6),
          contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          actionsPadding: const EdgeInsets.fromLTRB(12, 0, 14, 12),
          title: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: dc.card,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: dc.border),
                ),
                alignment: Alignment.center,
                child: Icon(_artifactIcon(item.language, item.title), size: 17, color: dc.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: dc.text),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _languageLabel(item.language),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: dc.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 600,
            height: 400,
            child: Container(
              decoration: BoxDecoration(
                color: markdown ? dc.surface : dc.codeBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: dc.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: markdown
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(18),
                      child: SizedBox(width: double.infinity, child: MarkdownView(item.code)),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(14),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SelectableText(
                          item.code.isEmpty ? '(empty)' : item.code,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontFamilyFallback: kMonoFallback,
                            fontSize: 12.5,
                            height: 1.5,
                            color: dc.text,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Close')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.widgets_outlined, size: 15),
              label: const Text('Open in Artifacts'),
            ),
          ],
        );
      },
    );
    if (openInArtifacts == true) state.setSection('artifacts');
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final working = state.sending || state.live.active;
    final artifacts = _collectArtifacts(state);
    final stats = _toolStats(state);
    final steps = _progressSteps(state, artifacts, stats);
    final runningTool = state.live.runningTool?.trim();
    final folderCard = _folderCard(c, state);

    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context, state, c),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _progressCard(
                    c,
                    state,
                    steps,
                    working: working,
                    toolUses: stats.$1,
                    fileEdits: stats.$2,
                    runningTool: (runningTool == null || runningTool.isEmpty) ? null : runningTool,
                  ),
                  const SizedBox(height: 12),
                  _artifactsCard(context, state, c, artifacts),
                  const SizedBox(height: 12),
                  _followUpCard(c, state),
                  if (folderCard != null) ...[
                    const SizedBox(height: 12),
                    folderCard,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, AppState state, AppColors c) {
    final path = state.workspacePath.trim();
    final hasFolder = path.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClaudeMark(size: 18, color: c.accent),
              const SizedBox(width: 8),
              Text(
                'Cowork',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.3, height: 1.1),
              ),
              const Spacer(),
              Text(
                state.activeConversation != null ? 'Session' : 'New session',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.faint),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: hasFolder ? path : 'No folder selected',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                    decoration: BoxDecoration(
                      color: hasFolder ? c.surface : c.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 14, color: hasFolder ? c.accent : c.faint),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            hasFolder ? _basename(path) : 'No folder selected',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: hasFolder ? c.text : c.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              HoverBuilder(
                onTap: () => _chooseFolder(context, state),
                builder: (context, hovering) => AnimatedContainer(
                  duration: const Duration(milliseconds: 110),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: hovering ? c.accent.withValues(alpha: 0.18) : c.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.accent.withValues(alpha: 0.32)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.create_new_folder_outlined, size: 14, color: c.accent),
                      const SizedBox(width: 5),
                      Text(
                        'Choose folder',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accent, height: 1.2),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cardHeader(
    AppColors c, {
    required String title,
    required bool expanded,
    required VoidCallback onToggle,
    Widget? trailing,
  }) {
    return HoverBuilder(
      onTap: onToggle,
      builder: (context, hovering) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.1, height: 1.2),
            ),
            const Spacer(),
            ?trailing,
            const SizedBox(width: 2),
            RotatingChevron(expanded: expanded, color: hovering ? c.text : c.muted),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Progress card
  // ---------------------------------------------------------------------------

  Widget _progressCard(
    AppColors c,
    AppState state,
    List<_ProgressStep> steps, {
    required bool working,
    required int toolUses,
    required int fileEdits,
    required String? runningTool,
  }) {
    final doneCount = steps.where((s) => s.state == _StepState.done).length;
    final allDone = steps.isNotEmpty && doneCount == steps.length;
    Widget? trailing;
    if (working) {
      trailing = Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Pill('Working', color: c.accent, background: c.accentSoft, fontSize: 10.5),
      );
    } else if (allDone) {
      trailing = Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Pill('Done', color: c.success, icon: Icons.check_rounded, fontSize: 10.5),
      );
    }

    return CardBox(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            c,
            title: 'Progress',
            expanded: _progressExpanded,
            onToggle: () => setState(() => _progressExpanded = !_progressExpanded),
            trailing: trailing,
          ),
          if (_progressExpanded) ...[
            const SizedBox(height: 6),
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 9),
                child: _stepRow(c, steps[i], i + 1, busy: working),
              ),
            if (state.sending)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    LoadingDots(color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Working on task…',
                        style: TextStyle(fontSize: 12, color: c.muted, height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
            if (runningTool != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(strokeWidth: 1.7, color: c.accent),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Running $runningTool',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.muted, height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
            if (!working && (toolUses > 0 || fileEdits > 0))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Icon(Icons.handyman_outlined, size: 13, color: c.faint),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_plural(toolUses, 'tool call')}${fileEdits > 0 ? ' · ${_plural(fileEdits, 'file edit')}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: c.faint),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _stepRow(AppColors c, _ProgressStep step, int number, {required bool busy}) {
    final isDone = step.state == _StepState.done;
    final isActive = step.state == _StepState.active;
    final muted = !isDone && !isActive;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _stepBadge(c, step.state, number, spinning: busy),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  step.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: muted ? FontWeight.w500 : FontWeight.w600,
                    color: muted ? c.muted : c.text,
                    height: 1.3,
                  ),
                ),
                if (step.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    step.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.6, color: c.muted, height: 1.35),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _stepBadge(AppColors c, _StepState state, int number, {required bool spinning}) {
    const size = 22.0;
    if (state == _StepState.done) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: const Icon(Icons.check_rounded, size: 14, color: Colors.white),
      );
    }
    if (state == _StepState.active) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: c.accentSoft,
          shape: BoxShape.circle,
          border: Border.all(color: c.accent, width: 1.5),
        ),
        alignment: Alignment.center,
        child: spinning
            ? SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent),
              )
            : Text(
                '$number',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.accent, height: 1.0),
              ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.surface,
        shape: BoxShape.circle,
        border: Border.all(color: c.border, width: 1.2),
      ),
      alignment: Alignment.center,
      child: Text(
        '$number',
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.faint, height: 1.0),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Artifacts card
  // ---------------------------------------------------------------------------

  Widget _artifactsCard(BuildContext context, AppState state, AppColors c, List<_ArtifactItem> items) {
    return CardBox(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            c,
            title: 'Artifacts',
            expanded: _artifactsExpanded,
            onToggle: () => setState(() => _artifactsExpanded = !_artifactsExpanded),
            trailing: items.isEmpty
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      '${items.length}',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.faint),
                    ),
                  ),
          ),
          if (_artifactsExpanded) ...[
            const SizedBox(height: 4),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                child: Text(
                  'No artifacts yet. Files and docs created during the task will appear here.',
                  style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.45),
                ),
              )
            else
              for (final item in items) _artifactRow(context, state, c, item),
          ],
        ],
      ),
    );
  }

  Widget _artifactRow(BuildContext context, AppState state, AppColors c, _ArtifactItem item) {
    return HoverBuilder(
      onTap: () => _showArtifactPreview(context, state, item),
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.fromLTRB(7, 7, 5, 7),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover.withValues(alpha: 0.75) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: c.border),
              ),
              alignment: Alignment.center,
              child: Icon(_artifactIcon(item.language, item.title), size: 16, color: c.muted),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text, height: 1.3),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    _languageLabel(item.language),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.muted, height: 1.3),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 17, color: hovering ? c.text : c.faint),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Follow-up card
  // ---------------------------------------------------------------------------

  Widget _followUpCard(AppColors c, AppState state) {
    final sending = state.sending;
    return CardBox(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Follow-up',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.1, height: 1.2),
          ),
          const SizedBox(height: 1),
          Text(
            'How detailed do you want this?',
            style: TextStyle(fontSize: 12.2, color: c.muted, height: 1.35),
          ),
          const SizedBox(height: 8),
          if (_followUpSkipped)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Follow-up skipped. Pick an option again or ask your own question below.',
                      style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: sending ? null : () => setState(() => _followUpSkipped = false),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Show options', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            )
          else
            for (final option in _kFollowUpOptions)
              _followUpOptionRow(
                c,
                option,
                enabled: !sending,
                onTap: () => _sendFollowUp(state, option.prompt),
              ),
          const SizedBox(height: 8),
          _followUpInput(c, state),
          if (!_followUpSkipped) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                HoverBuilder(
                  onTap: sending ? null : () => setState(() => _followUpSkipped = true),
                  builder: (context, hovering) => AnimatedContainer(
                    duration: const Duration(milliseconds: 110),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: (!sending && hovering) ? c.cardHover : c.card,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: c.border),
                    ),
                    child: Text(
                      'Skip',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: sending ? c.faint : c.muted,
                        height: 1.2,
                      ),
                    ),
                  ),
                ),
                if (sending) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Available when the response finishes',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 11, color: c.faint),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _followUpOptionRow(
    AppColors c,
    _FollowUpOption option, {
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return HoverBuilder(
      onTap: enabled ? onTap : null,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
        decoration: BoxDecoration(
          color: enabled && hovering ? c.card : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: enabled && hovering ? c.border : Colors.transparent),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    option.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.8,
                      fontWeight: FontWeight.w600,
                      color: enabled ? c.text : c.faint,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    option.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: enabled ? c.muted : c.faint,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: c.card,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  option.shortcut,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: enabled ? c.muted : c.faint,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _followUpInput(AppColors c, AppState state) {
    final canSend = !state.sending && _followUpController.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 1, 3, 1),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: TextField(
              controller: _followUpController,
              enabled: !state.sending,
              minLines: 1,
              maxLines: 3,
              style: TextStyle(fontSize: 12.8, color: c.text, height: 1.4),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                filled: false,
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 9),
                hintText: 'Type something else…',
                hintStyle: TextStyle(fontSize: 12.8, color: c.faint),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _followUpSendButton(
            c,
            enabled: canSend,
            onTap: () => _sendFollowUp(state, _followUpController.text),
          ),
        ],
      ),
    );
  }

  Widget _followUpSendButton(AppColors c, {required bool enabled, required VoidCallback onTap}) {
    return HoverBuilder(
      onTap: enabled ? onTap : null,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: enabled ? (hovering ? c.accent.withValues(alpha: 0.86) : c.accent) : c.border,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.arrow_upward_rounded,
          size: 15,
          color: enabled ? Colors.white : c.faint,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Folder files card
  // ---------------------------------------------------------------------------

  Widget? _folderCard(AppColors c, AppState state) {
    final path = state.workspacePath.trim();
    if (path.isEmpty) return null;
    final entries = _treeEntries();
    if (!_treeLoading && _tree == null) return null;
    final total = _treeTotal();
    final hidden = total > entries.length ? total - entries.length : 0;

    return CardBox(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardHeader(
            c,
            title: 'Folder files',
            expanded: _folderExpanded,
            onToggle: () => setState(() => _folderExpanded = !_folderExpanded),
            trailing: total > 0
                ? Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      '$total',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.faint),
                    ),
                  )
                : null,
          ),
          if (_folderExpanded) ...[
            const SizedBox(height: 2),
            if (_treeLoading && entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(strokeWidth: 1.7, color: c.accent),
                    ),
                    const SizedBox(width: 8),
                    Text('Loading files…', style: TextStyle(fontSize: 12.2, color: c.muted)),
                  ],
                ),
              )
            else if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 2),
                child: Text('This folder is empty.', style: TextStyle(fontSize: 12.2, color: c.muted)),
              )
            else ...[
              for (final entry in entries) _folderRow(c, entry),
              if (hidden > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 3, 6, 0),
                  child: Text('+$hidden more', style: TextStyle(fontSize: 11.3, color: c.faint)),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _folderRow(AppColors c, Map<String, dynamic> entry) {
    final isDir = entry['is_dir'] == true;
    final name = '${entry['name'] ?? ''}'.trim();
    if (name.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: Row(
        children: [
          Icon(
            isDir ? Icons.folder_outlined : Icons.description_outlined,
            size: 15,
            color: isDir ? c.accent : c.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isDir ? FontWeight.w600 : FontWeight.w400,
                color: c.text,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
