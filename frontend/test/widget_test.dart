import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:claude_desktop_clone/api.dart';
import 'package:claude_desktop_clone/app_state.dart';
import 'package:claude_desktop_clone/main.dart';
import 'package:claude_desktop_clone/models.dart';
import 'package:claude_desktop_clone/widgets/common.dart';
import 'package:claude_desktop_clone/widgets/message_view.dart';

class _FakeApi extends ApiClient {
  _FakeApi() : super('http://127.0.0.1:1');

  final List<Uri> getRequests = [];
  final List<String> postPaths = [];

  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    getRequests.add(Uri(path: path, queryParameters: query));
    if (path == '/api/conversations') return <dynamic>[];
    return <dynamic>[];
  }

  @override
  Future<dynamic> post(String path, [dynamic body]) async {
    postPaths.add(path);
    if (path.endsWith('/cancel')) return <String, dynamic>{'ok': true, 'cancelling': true};
    return <String, dynamic>{'ok': true};
  }
}

class _FakeStreamApi extends _FakeApi {
  @override
  Stream<ChatEvent> streamChat(ChatRequest request) async* {
    yield ChatEvent('conversation', {
      'conversation': {'id': 'conv_new', 'title': 'New chat', 'mode': 'chat'},
    });
    yield ChatEvent('message', {
      'message': {
        'id': 'msg_assistant',
        'role': 'assistant',
        'blocks': [
          {'type': 'text', 'text': 'Partial answer'},
        ],
      },
    });
    yield ChatEvent('done', {'cancelled': true});
  }
}

// 1x1 RGBA PNG generated locally (valid image bytes).
const _tinyPngBase64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==';

void main() {
  test('default API base is a valid URL', () {
    expect(Uri.tryParse(defaultApiBase())?.hasScheme, isTrue);
  });

  test('Conversation parses backend JSON', () {
    final conv = Conversation.fromJson({
      'id': 'conv_1',
      'title': 'Hello',
      'endpoint_id': 'ep_1',
      'model': 'claude-opus-5-6',
      'effort': 'high',
      'thinking': true,
      'incognito': false,
      'mode': 'chat',
      'message_count': 3,
    });
    expect(conv.title, 'Hello');
    expect(conv.thinking, isTrue);
    expect(conv.effort, 'high');
  });

  test('Block parses tool_result images', () {
    final b = Block.fromJson({
      'type': 'tool_result',
      'name': 'mcp__Computer_Use__screenshot',
      'content': 'Screenshot 1024x768',
      'images': [
        {'media_type': 'image/png', 'data': 'iVBORw0KGgo='},
      ],
    });
    expect(b.images.length, 1);
    expect(b.images.first.mediaType, 'image/png');
    expect((b.toJson()['images'] as List).length, 1);
  });

  testWidgets('app boots to a connection screen when backend is unreachable', (tester) async {
    await tester.pumpWidget(const ClaudeCloneApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // The splash or the connection-error screen should be visible.
    expect(find.textContaining('Claude').evaluate().isNotEmpty || find.textContaining('backend').evaluate().isNotEmpty, isTrue);
  });

  testWidgets('setConversationSearch debounces and sends q query', (tester) async {
    final api = _FakeApi();
    final state = AppState(api);
    addTearDown(state.dispose);

    state.setConversationSearch('hello');
    expect(state.conversationSearch, 'hello');
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.getRequests, isEmpty);

    state.setConversationSearch('hello world');
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.getRequests, isEmpty);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(api.getRequests.length, 1);
    expect(api.getRequests.single.path, '/api/conversations');
    expect(api.getRequests.single.queryParameters, {'q': 'hello world'});

    state.clearConversationSearch();
    await tester.pump();
    expect(state.conversationSearch, '');
    expect(api.getRequests.last.queryParameters, isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('stopGeneration cancels active turn and unlocks UI', (tester) async {
    final api = _FakeApi();
    final state = AppState(api);
    addTearDown(state.dispose);

    state.activeConversation = Conversation.fromJson({'id': 'conv_1', 'title': 'Test', 'mode': 'chat'});
    state.messages = [Message.fromJson({
      'id': 'msg_1',
      'role': 'user',
      'blocks': [
        {'type': 'text', 'text': 'Hello'},
      ],
    })];
    state.sending = true;
    state.live.start(0);
    state.live.blocks.add(LiveBlock(kind: 'text', text: 'partial'));

    await state.stopGeneration();

    expect(state.sending, isFalse);
    expect(state.live.active, isFalse);
    expect(state.live.blocks, isEmpty);
    expect(state.activeConversation?.id, 'conv_1');
    expect(state.messages.length, 1);
    expect(api.postPaths, contains('/api/conversations/conv_1/cancel'));
    expect(state.statusNotice, isNotNull);
  });

  testWidgets('cancelled done event keeps partial assistant message and settles UI', (tester) async {
    final api = _FakeStreamApi();
    final state = AppState(api);
    addTearDown(state.dispose);
    state.selectedEndpointId = 'ep_1';
    state.selectedModel = 'model_1';

    await state.sendMessage('hello');
    await tester.pump();

    expect(state.sending, isFalse);
    expect(state.live.active, isFalse);
    expect(state.activeConversation?.id, 'conv_new');
    expect(state.messages.any((m) => m.role == 'assistant' && (m.blocks.first.text ?? '').contains('Partial answer')), isTrue);
    expect(state.chatError, isNull);
    expect(state.statusNotice, isNotNull);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('ToolResultCard auto-expands and renders screenshot images', (tester) async {
    final state = AppState(_FakeApi());
    addTearDown(state.dispose);

    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        home: Scaffold(
          body: ToolResultCard(
            name: 'mcp__Computer_Use__screenshot',
            content: 'Screenshot 1024x768',
            images: const [ToolImage(mediaType: 'image/png', data: _tinyPngBase64)],
          ),
        ),
      ),
    ));
    await tester.pump();

    // Auto-expanded: content and image are immediately visible.
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Screenshot 1024x768'), findsOneWidget);
    expect(find.text('Screenshot · Computer_Use result'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Toggle still collapses and re-expands.
    await tester.tap(find.text('Screenshot · Computer_Use result'));
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.text('Screenshot · Computer_Use result'), findsNothing);
    // Collapsed header shows the preview instead.
    expect(find.text('Screenshot 1024x768'), findsOneWidget);

    await tester.tap(find.text('Screenshot 1024x768'));
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
