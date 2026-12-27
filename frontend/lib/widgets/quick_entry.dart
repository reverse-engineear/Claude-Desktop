import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n.dart';
import '../theme.dart';
import 'common.dart';

/// Floating incognito quick-chat composer. It talks to `/api/chat` directly and
/// never mutates the main chat state.
class QuickEntryOverlay extends StatefulWidget {
  final AppState state;
  final VoidCallback onClose;

  const QuickEntryOverlay({super.key, required this.state, required this.onClose});

  @override
  State<QuickEntryOverlay> createState() => _QuickEntryOverlayState();
}

class _QuickEntryOverlayState extends State<QuickEntryOverlay> {
  final TextEditingController _controller = TextEditingController();
  late final FocusNode _focusNode;
  bool _webSearch = true;
  bool _sending = false;
  String? _error;
  String _response = '';
  String? _conversationId;

  @override
  void initState() {
    super.initState();
    _webSearch = widget.state.webSearchEnabled;
    _focusNode = FocusNode(onKeyEvent: _handleKey);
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
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (!HardwareKeyboard.instance.isShiftPressed) {
        unawaited(_send());
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  String _extractAssistantText(Map<String, dynamic> data) {
    final messages = data['messages'];
    if (messages is List) {
      for (final m in messages.reversed) {
        if (m is Map && m['role'] == 'assistant') {
          final blocks = m['blocks'];
          final parts = <String>[];
          if (blocks is List) {
            for (final b in blocks) {
              if (b is Map && b['type'] == 'text') {
                final text = b['text'];
                if (text is String && text.trim().isNotEmpty) parts.add(text);
              }
            }
          }
          if (parts.isNotEmpty) return parts.join('\n\n');
        }
      }
    }
    for (final key in const ['response', 'text', 'content', 'output']) {
      final v = data[key];
      if (v is String && v.trim().isNotEmpty) return v;
    }
    return '';
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final state = widget.state;
    setState(() {
      _sending = true;
      _error = null;
      _response = '';
      _conversationId = null;
    });
    try {
      final raw = await state.api.post('/api/chat', {
        'message': text,
        'endpoint_id': state.selectedEndpointId,
        'model': state.selectedModel,
        'mode': 'chat',
        'incognito': true,
        'web_search': _webSearch,
      });
      final data = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final reply = _extractAssistantText(data);
      final cid = data['conversation_id']?.toString();
      if (!mounted) return;
      setState(() {
        _response = reply.isEmpty ? 'The model returned no text.' : reply;
        _conversationId = (cid != null && cid.isNotEmpty) ? cid : null;
        _sending = false;
      });
      _controller.clear();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _sending = false;
      });
    }
  }

  void _reset() {
    setState(() {
      _response = '';
      _error = null;
      _conversationId = null;
    });
    _controller.clear();
    _focusNode.requestFocus();
  }

  Future<void> _copyResponse(String lang) async {
    await Clipboard.setData(ClipboardData(text: _response));
    if (mounted) showToast(context, tr(lang, 'copied'));
  }

  void _openInMainChat() {
    final id = _conversationId;
    if (id == null) return;
    widget.onClose();
    unawaited(widget.state.openConversation(id));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final c = AppColors.of(context);
    final lang = state.settings.language;
    final endpoint = state.selectedEndpoint;
    final model = state.selectedModelInfo;
    final endpointLabel = endpoint?.name ?? (state.selectedEndpointId.isEmpty ? 'No endpoint' : state.selectedEndpointId);
    final modelLabel = model?.name ?? (state.selectedModel.isEmpty ? 'No model selected' : state.selectedModel);

    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxHeight = math.max(260.0, constraints.maxHeight - 36);
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: ColoredBox(color: Colors.black.withValues(alpha: c.isDark ? 0.45 : 0.18)),
                ),
              ),
              Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 432, maxHeight: maxHeight),
                    child: Material(
                      color: c.surface,
                      elevation: 18,
                      shadowColor: Colors.black.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: c.border),
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(14, 12, 12, 14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(8)),
                                    alignment: Alignment.center,
                                    child: Icon(Icons.bolt_rounded, size: 16, color: c.accent),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tr(lang, 'quickEntry'),
                                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text, height: 1.2),
                                        ),
                                        const SizedBox(height: 1),
                                        Row(
                                          children: [
                                            Icon(Icons.visibility_off_outlined, size: 11, color: c.faint),
                                            const SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                'Incognito · separate from main chat',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 10.8, color: c.faint, height: 1.2),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Close',
                                    iconSize: 18,
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.close_rounded, color: c.muted),
                                    onPressed: widget.onClose,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                                decoration: BoxDecoration(
                                  color: c.card,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: c.border),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.memory_rounded, size: 14, color: c.muted),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '$endpointLabel · $modelLabel',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.muted),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _controller,
                                focusNode: _focusNode,
                                autofocus: true,
                                minLines: 3,
                                maxLines: 6,
                                style: TextStyle(fontSize: 13.5, color: c.text, height: 1.45),
                                decoration: InputDecoration(
                                  hintText: 'Ask something quickly…',
                                  hintStyle: TextStyle(fontSize: 13.5, color: c.faint),
                                  contentPadding: const EdgeInsets.all(11),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  HoverBuilder(
                                    onTap: _sending ? null : () => setState(() => _webSearch = !_webSearch),
                                    builder: (context, hovering) => Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: _webSearch ? c.accentSoft : (hovering ? c.cardHover : c.card),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: _webSearch ? c.accent.withValues(alpha: 0.45) : c.border),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.public_rounded, size: 13, color: _webSearch ? c.accent : c.muted),
                                          const SizedBox(width: 5),
                                          Text(
                                            tr(lang, 'webSearch'),
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: _webSearch ? c.accent : c.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Enter to send · Shift+Enter newline',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(fontSize: 10.2, color: c.faint),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.icon(
                                    onPressed: _sending ? null : () => unawaited(_send()),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      minimumSize: const Size(0, 36),
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600),
                                    ),
                                    icon: _sending
                                        ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                        : const Icon(Icons.send_rounded, size: 15),
                                    label: Text(_sending ? tr(lang, 'sending') : tr(lang, 'send')),
                                  ),
                                ],
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: c.dangerSoft,
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(color: c.danger.withValues(alpha: 0.35)),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: SelectableText(
                                          _error!,
                                          style: TextStyle(fontSize: 12.3, color: c.danger, height: 1.4),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (_response.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                                  decoration: BoxDecoration(
                                    color: c.bg,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: c.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(Icons.auto_awesome_rounded, size: 13, color: c.accent),
                                          const SizedBox(width: 5),
                                          Text(
                                            tr(lang, 'response'),
                                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.muted),
                                          ),
                                          const Spacer(),
                                          TextButton.icon(
                                            onPressed: () => _copyResponse(lang),
                                            style: TextButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                              minimumSize: const Size(0, 26),
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                            ),
                                            icon: const Icon(Icons.copy_rounded, size: 13),
                                            label: Text(tr(lang, 'copy')),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxHeight: 190),
                                        child: SingleChildScrollView(
                                          child: SelectableText(
                                            _response,
                                            style: TextStyle(fontSize: 12.8, color: c.text, height: 1.48),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        alignment: WrapAlignment.end,
                                        children: [
                                          if (_conversationId != null)
                                            OutlinedButton.icon(
                                              onPressed: _openInMainChat,
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                                minimumSize: const Size(0, 30),
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                              ),
                                              icon: const Icon(Icons.open_in_new_rounded, size: 14),
                                              label: Text(tr(lang, 'openInMainChat')),
                                            ),
                                          TextButton.icon(
                                            onPressed: _sending ? null : _reset,
                                            style: TextButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                              minimumSize: const Size(0, 30),
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                            ),
                                            icon: const Icon(Icons.add_rounded, size: 15),
                                            label: Text(tr(lang, 'sendAnother')),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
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
}
