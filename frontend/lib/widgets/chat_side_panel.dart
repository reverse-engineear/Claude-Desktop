import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../theme.dart';
import 'common.dart';
import 'markdown_view.dart';

class _SideMessage {
  final String role;
  final String text;
  const _SideMessage(this.role, this.text);
}

List<_SideMessage> _parseSideMessages(dynamic response) {
  final messages = <_SideMessage>[];
  if (response is! Map) return messages;
  final rawList = response['messages'];
  if (rawList is! List) return messages;
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final role = raw['role']?.toString() ?? '';
    if (role != 'user' && role != 'assistant') continue;
    final blocks = raw['blocks'];
    final texts = <String>[];
    if (blocks is List) {
      for (final b in blocks) {
        if (b is Map && b['type'] == 'text') {
          final t = b['text']?.toString() ?? '';
          if (t.trim().isNotEmpty) texts.add(t);
        }
      }
    }
    if (texts.isNotEmpty) {
      messages.add(_SideMessage(role, texts.join('\n\n')));
    }
  }
  return messages;
}

/// A compact, independent incognito chat shown beside the main conversation.
///
/// Uses the non-streaming `POST /api/chat` endpoint with `incognito: true` and
/// keeps its own conversation id so it never touches the main chat history.
class ChatSidePanel extends StatefulWidget {
  final AppState? state;

  const ChatSidePanel({super.key, this.state});

  @override
  State<ChatSidePanel> createState() => _ChatSidePanelState();
}

class _ChatSidePanelState extends State<ChatSidePanel> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  final List<_SideMessage> _messages = [];
  String? _conversationId;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    final state = widget.state ?? AppScope.of(context, listen: false);
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    setState(() {
      _sending = true;
      _error = null;
      _messages.add(_SideMessage('user', text));
    });
    _scrollToBottom();
    try {
      final body = <String, dynamic>{
        if (_conversationId != null) 'conversation_id': _conversationId,
        if (state.selectedEndpointId.isNotEmpty) 'endpoint_id': state.selectedEndpointId,
        if (state.selectedModel.isNotEmpty) 'model': state.selectedModel,
        'message': text,
        'incognito': true,
        'mode': 'chat',
        'effort': state.effort,
        'thinking': state.thinking,
        'web_search': state.webSearchEnabled,
        'deep_research': false,
        'skill_ids': const <String>[],
      };
      final res = await state.api.post('/api/chat', body);
      if (!mounted) return;
      final parsed = _parseSideMessages(res);
      setState(() {
        if (res is Map) {
          final cid = res['conversation_id'];
          if (cid is String && cid.isNotEmpty) _conversationId = cid;
        }
        if (parsed.isNotEmpty) {
          _messages
            ..clear()
            ..addAll(parsed);
        }
        _sending = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '$e';
      });
    }
    _scrollToBottom();
    if (mounted) _focusNode.requestFocus();
  }

  void _reset() {
    if (_sending) return;
    setState(() {
      _messages.clear();
      _conversationId = null;
      _error = null;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final passed = widget.state;
    if (passed != null) {
      return AnimatedBuilder(
        animation: passed,
        builder: (context, _) => _buildPanel(context, passed),
      );
    }
    return _buildPanel(context, AppScope.of(context));
  }

  Widget _buildPanel(BuildContext context, AppState state) {
    final c = AppColors.of(context);
    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: c.bg,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Container(
            height: 50,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: c.bg.withValues(alpha: 0.92),
              border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.6))),
            ),
            child: Row(
              children: [
                Icon(Icons.forum_outlined, size: 16, color: c.muted),
                const SizedBox(width: 7),
                Text('Side chat', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text)),
                const SizedBox(width: 6),
                const Pill('Incognito', color: Colors.grey),
                const Spacer(),
                Tooltip(
                  message: 'New side chat',
                  child: InkWell(
                    onTap: _reset,
                    borderRadius: BorderRadius.circular(7),
                    child: Padding(padding: const EdgeInsets.all(5), child: Icon(Icons.add_rounded, size: 17, color: c.muted)),
                  ),
                ),
                const SizedBox(width: 2),
                Tooltip(
                  message: 'Close side chat',
                  child: InkWell(
                    onTap: state.toggleSideChat,
                    borderRadius: BorderRadius.circular(7),
                    child: Padding(padding: const EdgeInsets.all(5), child: Icon(Icons.close_rounded, size: 17, color: c.muted)),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _messages.isEmpty && !_sending
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.forum_outlined, size: 26, color: c.faint),
                          const SizedBox(height: 10),
                          Text('Ask a quick side question', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
                          const SizedBox(height: 5),
                          Text(
                            'This chat is independent and incognito — it never touches your main conversation or saved history.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.45),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    children: [
                      for (final m in _messages) _messageBubble(context, m, c),
                      if (_sending)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent)),
                              const SizedBox(width: 8),
                              Text('Thinking…', style: TextStyle(fontSize: 12.5, color: c.muted)),
                            ],
                          ),
                        ),
                      if (_error != null)
                        Container(
                          margin: const EdgeInsets.only(top: 6, bottom: 6),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: c.dangerSoft,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: c.danger.withValues(alpha: 0.35)),
                          ),
                          child: Text(_error!, style: TextStyle(fontSize: 12.5, color: c.danger, height: 1.4)),
                        ),
                    ],
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border.withValues(alpha: 0.7)))),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): () {
                        if (!_sending) _send();
                      },
                    },
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      enabled: !_sending,
                      minLines: 1,
                      maxLines: 4,
                      style: TextStyle(fontSize: 13.5, color: c.text, height: 1.45),
                      decoration: InputDecoration(
                        hintText: 'Ask a quick question…',
                        hintStyle: TextStyle(fontSize: 13.5, color: c.faint),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        isDense: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Send',
                  child: InkWell(
                    onTap: _sending ? null : _send,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _sending ? c.border : c.accent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Icon(Icons.arrow_upward_rounded, size: 18, color: _sending ? c.faint : Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageBubble(BuildContext context, _SideMessage m, AppColors c) {
    if (m.role == 'user') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(color: c.userBubble, borderRadius: BorderRadius.circular(13)),
              child: SelectableText(m.text, style: TextStyle(fontSize: 13.5, color: c.text, height: 1.5)),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(5)),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 10, color: Colors.white),
              ),
              const SizedBox(width: 6),
              Text('Claude', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.text)),
            ],
          ),
          const SizedBox(height: 5),
          MarkdownView(m.text, compact: true),
        ],
      ),
    );
  }
}
