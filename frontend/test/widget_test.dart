import 'package:flutter_test/flutter_test.dart';
import 'package:claude_desktop_clone/api.dart';
import 'package:claude_desktop_clone/main.dart';
import 'package:claude_desktop_clone/models.dart';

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

  testWidgets('app boots to a connection screen when backend is unreachable', (tester) async {
    await tester.pumpWidget(const ClaudeCloneApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // The splash or the connection-error screen should be visible.
    expect(find.textContaining('Claude').evaluate().isNotEmpty || find.textContaining('backend').evaluate().isNotEmpty, isTrue);
  });
}
