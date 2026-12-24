import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';
import 'markdown_view.dart';

({IconData icon, String label}) toolDisplay(String name) {
  if (name.startsWith('mcp__')) {
    final rest = name.substring(5);
    final idx = rest.indexOf('__');
    final server = idx >= 0 ? rest.substring(0, idx) : rest;
    final tool = idx >= 0 ? rest.substring(idx + 2) : '';
    return (icon: Icons.extension_rounded, label: '${_humanize(tool)} · $server');
  }
  switch (name) {
    case 'web_search':
      return (icon: Icons.travel_explore_rounded, label: 'Web search');
    case 'fetch_url':
      return (icon: Icons.link_rounded, label: 'Fetch URL');
    case 'list_directory':
      return (icon: Icons.folder_open_rounded, label: 'List folder');
    case 'read_file':
      return (icon: Icons.description_outlined, label: 'Read file');
    case 'write_file':
      return (icon: Icons.edit_note_rounded, label: 'Write file');
    case 'edit_file':
      return (icon: Icons.drive_file_rename_outline_rounded, label: 'Edit file');
    case 'search_files':
      return (icon: Icons.search_rounded, label: 'Search files');
    case 'run_command':
      return (icon: Icons.terminal_rounded, label: 'Run command');
    case 'list_skills':
      return (icon: Icons.extension_outlined, label: 'List skills');
    case 'load_skill':
      return (icon: Icons.auto_stories_outlined, label: 'Load skill');
    case 'remember':
      return (icon: Icons.psychology_alt_outlined, label: 'Save memory');
    default:
      return (icon: Icons.build_outlined, label: _humanize(name));
  }
}

String _humanize(String raw) {
  final s = raw.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  if (s.isEmpty) return raw;
  return s[0].toUpperCase() + s.substring(1);
}

String toolSummary(String name, dynamic input) {
  if (input is! Map) return '';
  String first(dynamic v) => v is String ? v : (v == null ? '' : '$v');
  switch (name) {
    case 'read_file':
    case 'write_file':
    case 'edit_file':
      return first(input['path']);
    case 'list_directory':
      return first(input['path']).isEmpty ? '.' : first(input['path']);
    case 'search_files':
      return first(input['pattern']);
    case 'run_command':
      return first(input['command']);
    case 'fetch_url':
      return first(input['url']);
    case 'load_skill':
      return first(input['name']);
    case 'remember':
      return first(input['content']);
    case 'web_search':
      return first(input['query']);
    default:
      final entries = input.entries.take(2).map((e) => '${e.key}: ${e.value}').join(', ');
      return entries;
  }
}

class UserMessageView extends StatelessWidget {
  final Message message;

  const UserMessageView({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final textBlocks = message.blocks.where((b) => b.type == 'text').toList();
    final attachments = message.blocks.where((b) => b.type == 'attachment').toList();
    final text = textBlocks.map((b) => b.text ?? '').join('\n').trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (text.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                decoration: BoxDecoration(color: c.userBubble, borderRadius: BorderRadius.circular(16)),
                child: SelectableText(text, style: TextStyle(color: c.text, fontSize: 14.8, height: 1.55)),
              ),
            ),
          if (attachments.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: text.isEmpty ? 0 : 7),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 6,
                runSpacing: 6,
                children: attachments.map((a) {
                  final isImage = (a.mime ?? '').startsWith('image/') && a.data != null;
                  return Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isImage)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.memory(base64Decode(a.data!), width: 56, height: 56, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: c.muted, size: 20)),
                          )
                        else
                          Icon(Icons.attach_file_rounded, size: 15, color: c.muted),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(a.name ?? 'attachment', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.text)),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

class ThinkingBlock extends StatefulWidget {
  final String thinking;
  final bool streaming;

  const ThinkingBlock({super.key, required this.thinking, this.streaming = false});

  @override
  State<ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<ThinkingBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final settings = AppScope.of(context).settings;
    if (!settings.showThinking) return const SizedBox.shrink();
    final wordCount = widget.thinking.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.thinkingBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HoverBuilder(
            onTap: () => setState(() => _expanded = !_expanded),
            builder: (context, hovering) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              child: Row(
                children: [
                  Icon(widget.streaming ? Icons.psychology_rounded : Icons.psychology_outlined, size: 15, color: c.muted),
                  const SizedBox(width: 7),
                  Text(
                    widget.streaming ? 'Thinking…' : 'Thought for a moment',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted),
                  ),
                  const SizedBox(width: 6),
                  Text('$wordCount words', style: TextStyle(fontSize: 11.5, color: c.faint)),
                  const Spacer(),
                  RotatingChevron(expanded: _expanded, color: c.faint),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
              child: SelectableText(
                widget.thinking.trim().isEmpty ? '…' : widget.thinking.trim(),
                style: TextStyle(fontSize: 12.8, height: 1.55, color: c.muted, fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}

class ToolUseCard extends StatefulWidget {
  final String name;
  final dynamic input;
  final bool running;
  final bool streaming;
  final String partialJson;

  const ToolUseCard({super.key, required this.name, this.input, this.running = false, this.streaming = false, this.partialJson = ''});

  @override
  State<ToolUseCard> createState() => _ToolUseCardState();
}

class _ToolUseCardState extends State<ToolUseCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final display = toolDisplay(widget.name);
    final input = widget.input ?? _tryDecode(widget.partialJson);
    final summary = toolSummary(widget.name, input);
    final running = widget.running || widget.streaming;
    final borderColor = running ? c.accent.withValues(alpha: 0.55) : c.border;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(11), border: Border.all(color: borderColor)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HoverBuilder(
            onTap: () => setState(() => _expanded = !_expanded),
            builder: (context, hovering) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(color: hovering ? c.card : Colors.transparent, borderRadius: BorderRadius.circular(11)),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(7), border: Border.all(color: c.border)),
                    alignment: Alignment.center,
                    child: running ? SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent)) : Icon(display.icon, size: 14, color: c.muted),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(display.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text, height: 1.25)),
                        if (summary.isNotEmpty)
                          Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.muted, height: 1.35)),
                      ],
                    ),
                  ),
                  if (running)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text('Running…', style: TextStyle(fontSize: 11.5, color: c.accent, fontWeight: FontWeight.w500)),
                    ),
                  RotatingChevron(expanded: _expanded, color: c.faint),
                ],
              ),
            ),
          ),
          if (_expanded)
            Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('Input', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.faint, letterSpacing: 0.4)),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: prettyJson(input)));
                          showToast(context, 'Copied input');
                        },
                        child: Row(
                          children: [
                            Icon(Icons.content_copy_rounded, size: 12, color: c.faint),
                            const SizedBox(width: 4),
                            Text('Copy', style: TextStyle(fontSize: 11, color: c.faint)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8)),
                    child: SelectableText(
                      widget.streaming && widget.partialJson.isNotEmpty ? widget.partialJson : prettyJson(input),
                      style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: c.text),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  dynamic _tryDecode(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(t);
    } catch (_) {
      return <String, dynamic>{'arguments': t};
    }
  }
}

class ToolResultCard extends StatefulWidget {
  final String name;
  final String content;
  final bool isError;
  final List<ToolImage> images;

  const ToolResultCard({super.key, required this.name, required this.content, this.isError = false, this.images = const []});

  @override
  State<ToolResultCard> createState() => _ToolResultCardState();
}

class _ToolResultCardState extends State<ToolResultCard> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.images.isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant ToolResultCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.images.isNotEmpty && oldWidget.images.isEmpty) {
      _expanded = true;
    }
  }

  Uint8List? _decode(String data) {
    try {
      return base64Decode(data);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final display = toolDisplay(widget.name);
    final lines = widget.content.split('\n');
    final preview = widget.content.trim().replaceAll(RegExp(r'\s+'), ' ');
    final imageCount = widget.images.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: widget.isError ? c.dangerSoft : c.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: widget.isError ? c.danger.withValues(alpha: 0.4) : c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HoverBuilder(
            onTap: () => setState(() => _expanded = !_expanded),
            builder: (context, hovering) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              child: Row(
                children: [
                  Icon(widget.isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 15, color: widget.isError ? c.danger : c.success),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _expanded ? '${display.label} result' : preview,
                      maxLines: _expanded ? 1 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: widget.isError ? c.danger : c.muted, fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (imageCount > 0) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.image_outlined, size: 13, color: c.accent),
                    const SizedBox(width: 3),
                    Text('$imageCount image${imageCount == 1 ? '' : 's'}', style: TextStyle(fontSize: 11, color: c.accent)),
                  ],
                  const SizedBox(width: 8),
                  Text('${lines.length} line${lines.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 11, color: c.faint)),
                  const SizedBox(width: 2),
                  RotatingChevron(expanded: _expanded, color: c.faint),
                ],
              ),
            ),
          ),
          if (_expanded)
            Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: widget.isError ? c.danger.withValues(alpha: 0.25) : c.border))),
              constraints: const BoxConstraints(maxHeight: 620),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.content.trim().isNotEmpty || widget.images.isEmpty)
                      SelectableText(
                        widget.content.trim().isEmpty ? '(empty)' : widget.content.trim(),
                        style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.5, color: c.text),
                      ),
                    for (final img in widget.images) ...[
                      const SizedBox(height: 8),
                      if (_decode(img.data) case final bytes?)
                        Container(
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                          clipBehavior: Clip.antiAlias,
                          child: Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, _, _) => Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text('Image could not be decoded (${img.mediaType})', style: TextStyle(fontSize: 12, color: c.muted)),
                            ),
                          ),
                        )
                      else
                        Text('Image could not be decoded (${img.mediaType})', style: TextStyle(fontSize: 12, color: c.muted)),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ToolResultMessageView extends StatelessWidget {
  final Message message;

  const ToolResultMessageView({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final results = message.blocks.where((b) => b.type == 'tool_result').toList();
    if (results.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 32, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final b in results)
            ToolResultCard(name: b.name ?? 'tool', content: b.content ?? '', isError: b.isError, images: b.images),
        ],
      ),
    );
  }
}

class AssistantMessageView extends StatelessWidget {
  final Message message;
  final bool isLast;
  final VoidCallback? onRegenerate;

  const AssistantMessageView({super.key, required this.message, this.isLast = false, this.onRegenerate});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final state = AppScope.of(context);
    final visibleBlocks = message.blocks.where((b) {
      if (b.type == 'thinking' && !state.settings.showThinking) return false;
      if (b.type == 'tool_use' && !state.settings.showToolDetails) return false;
      return true;
    }).toList();
    final plainText = message.blocks.where((b) => b.type == 'text').map((b) => b.text ?? '').join('\n').trim();

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(7)),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 13, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Text('Claude', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
              if (message.model != null && message.model!.isNotEmpty) ...[
                const SizedBox(width: 7),
                Text(message.model!, style: TextStyle(fontSize: 11.5, color: c.faint)),
              ],
              const Spacer(),
              if (plainText.isNotEmpty)
                _hoverAction(
                  context,
                  icon: Icons.content_copy_rounded,
                  tooltip: 'Copy response',
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: plainText));
                    showToast(context, 'Copied response');
                  },
                ),
              if (isLast && onRegenerate != null && !state.sending)
                _hoverAction(context, icon: Icons.refresh_rounded, tooltip: 'Regenerate response', onTap: onRegenerate!),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: visibleBlocks.map((b) {
                switch (b.type) {
                  case 'text':
                    final text = b.text ?? '';
                    if (text.trim().isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: MarkdownView(text),
                    );
                  case 'thinking':
                    return ThinkingBlock(thinking: b.thinking ?? '');
                  case 'tool_use':
                    return ToolUseCard(name: b.name ?? 'tool', input: b.input);
                  case 'tool_result':
                    return ToolResultCard(name: b.name ?? 'tool', content: b.content ?? '', isError: b.isError, images: b.images);
                  case 'attachment':
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.attach_file_rounded, size: 14, color: c.muted),
                          const SizedBox(width: 5),
                          Text(b.name ?? 'attachment', style: TextStyle(fontSize: 12.5, color: c.muted)),
                        ],
                      ),
                    );
                  case 'error':
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.danger.withValues(alpha: 0.35))),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
                          const SizedBox(width: 8),
                          Expanded(child: Text(b.text ?? 'Unknown error', style: TextStyle(fontSize: 13, color: c.danger, height: 1.45))),
                        ],
                      ),
                    );
                  default:
                    return const SizedBox.shrink();
                }
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hoverAction(BuildContext context, {required IconData icon, required String tooltip, required VoidCallback onTap}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 15, color: AppColors.of(context).faint),
        ),
      ),
    );
  }
}

class LiveMessageView extends StatelessWidget {
  final LiveState live;

  const LiveMessageView({super.key, required this.live});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final state = AppScope.of(context);
    final hasContent = live.blocks.any((b) => b.text.isNotEmpty || b.thinking.isNotEmpty || b.toolName.isNotEmpty || b.partialJson.isNotEmpty);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(7)),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 13, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Text('Claude', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
              const SizedBox(width: 8),
              if (!hasContent) LoadingDots(color: c.muted),
            ],
          ),
          const SizedBox(height: 8),
          if (live.blocks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < live.blocks.length; i++) _block(context, i, live.blocks[i], state),
                ],
              ),
            ),
          if (live.runningTool != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent)),
                  const SizedBox(width: 8),
                  Text('Running ${toolDisplay(live.runningTool!).label}…', style: TextStyle(fontSize: 12.5, color: c.muted, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _block(BuildContext context, int index, LiveBlock b, AppState state) {
    final isLastBlock = index == live.blocks.length - 1;
    switch (b.kind) {
      case 'thinking':
        return ThinkingBlock(thinking: b.thinking, streaming: !b.done);
      case 'tool_use':
        return ToolUseCard(
          name: b.toolName,
          running: live.runningToolId != null && b.toolId.isNotEmpty && live.runningToolId == b.toolId,
          streaming: !b.done,
          partialJson: b.partialJson,
        );
      case 'text':
      default:
        final text = b.text;
        if (text.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MarkdownView(text),
            if (!b.done && isLastBlock && live.runningTool == null) Padding(padding: const EdgeInsets.only(top: 2, bottom: 6), child: LoadingDots(color: state.settings.showThinking ? AppColors.of(context).muted : AppColors.of(context).faint)),
          ],
        );
    }
  }
}
