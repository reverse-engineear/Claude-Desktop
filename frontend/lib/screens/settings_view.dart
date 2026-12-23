import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _instructionsCtl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final state = AppScope.of(context, listen: false);
    _nameCtl = TextEditingController(text: state.settings.displayName);
    _instructionsCtl = TextEditingController(text: state.settings.customInstructions);
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _instructionsCtl.dispose();
    super.dispose();
  }

  Future<void> _toggleComputerUse(BuildContext context, bool value) async {
    if (value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enable computer use?'),
          content: const SizedBox(
            width: 460,
            child: Text(
              'Claude will be able to take screenshots of your entire desktop and control the mouse, keyboard and (if granted) the clipboard through the Computer Use MCP server.\n\n'
              'Safeguards:\n'
              '• Computer use tools are only given to chats whose permission mode is set to Full access.\n'
              '• Each session must call request_access for the applications it wants to use.\n'
              '• Screenshots are stored in the conversation history and sent to your configured model endpoint.\n\n'
              'You can turn this off again at any time.',
              style: TextStyle(fontSize: 13.5, height: 1.45),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enable computer use')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _patch({'computer_use_enabled': value}, toast: value ? 'Computer use enabled — switch a chat to Full access to use it' : 'Computer use disabled');
  }

  Future<void> _patch(Map<String, dynamic> patch, {String? toast}) async {
    final state = AppScope.of(context, listen: false);
    try {
      await state.updateSettings(patch);
      if (toast != null && mounted) showToast(context, toast);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final s = state.settings;
    return Column(
      children: [
        SectionHeader(
          title: 'Settings',
          subtitle: 'Preferences for the app and the default behavior of new chats.',
          actions: [
            TextButton.icon(
              onPressed: () => _patch({
                'theme': 'system',
                'display_name': 'there',
                'custom_instructions': '',
                'memory_enabled': true,
                'send_on_enter': true,
                'show_thinking': true,
                'default_thinking': false,
                'default_effort': 'medium',
                'enable_fetch_url': true,
                'show_tool_details': true,
                'computer_use_enabled': false,
              }, toast: 'Settings reset to defaults'),
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('Reset defaults'),
            ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 4, 28, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sectionCard(c, 'General', Icons.tune_rounded, [
                      _row(c, 'Theme', 'Choose light, dark, or follow the system appearance.', _themeSwitch(context, c, s.theme)),
                      const _Gap(),
                      _row(
                        c,
                        'What should Claude call you?',
                        'Used in the greeting and system prompt.',
                        SizedBox(
                          width: 210,
                          child: TextField(
                            controller: _nameCtl,
                            textAlign: TextAlign.end,
                            decoration: const InputDecoration(hintText: 'there'),
                            onSubmitted: (v) => _patch({'display_name': v.trim().isEmpty ? 'there' : v.trim()}, toast: 'Name updated'),
                          ),
                        ),
                      ),
                      const _Gap(),
                      _row(c, 'Send with Enter', 'When off, use the send button or ⌘/Ctrl+Enter.', Switch(value: s.sendOnEnter, onChanged: (v) => _patch({'send_on_enter': v}))),
                    ]),
                    const SizedBox(height: 14),
                    _sectionCard(c, 'Default model', Icons.memory_rounded, [
                      _row(
                        c,
                        'Default endpoint',
                        'Pre-selected for new chats and incognito sessions.',
                        SizedBox(
                          width: 230,
                          child: DropdownButtonFormField<String?>(
                            key: ValueKey('ep-${s.defaultEndpointId}'),
                            initialValue: state.endpoints.any((e) => e.id == s.defaultEndpointId) ? s.defaultEndpointId : null,
                            isExpanded: true,
                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                            items: [
                              const DropdownMenuItem<String?>(value: null, child: Text('Automatic (first endpoint)', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13))),
                              ...state.endpoints.map((e) => DropdownMenuItem<String?>(value: e.id, child: Text(e.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                            ],
                            onChanged: (v) => _patch({'default_endpoint_id': v}),
                          ),
                        ),
                      ),
                      const _Gap(),
                      _row(
                        c,
                        'Default model',
                        'Used when an endpoint has no explicit default.',
                        SizedBox(
                          width: 230,
                          child: DropdownButtonFormField<String?>(
                            key: ValueKey('model-${s.defaultModel}-${state.models.length}'),
                            initialValue: state.models.any((m) => m.id == s.defaultModel) ? s.defaultModel : null,
                            isExpanded: true,
                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                            items: [
                              const DropdownMenuItem<String?>(value: null, child: Text('Endpoint default', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13))),
                              ...state.models.map((m) => DropdownMenuItem<String?>(value: m.id, child: Text('${m.name} · ${m.endpointName}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                            ],
                            onChanged: (v) => _patch({'default_model': v}),
                          ),
                        ),
                      ),
                      const _Gap(),
                      _row(c, 'Extended thinking by default', 'New chats start with thinking enabled.', Switch(value: s.defaultThinking, onChanged: (v) => _patch({'default_thinking': v}, toast: v ? 'Thinking on by default' : 'Thinking off by default'))),
                      const _Gap(),
                      _row(
                        c,
                        'Default effort',
                        'How much thinking budget Claude uses when thinking is enabled.',
                        SizedBox(
                          width: 170,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('effort-${s.defaultEffort}'),
                            initialValue: kEffortLevels.contains(s.defaultEffort) ? s.defaultEffort : 'medium',
                            isExpanded: true,
                            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                            items: kEffortLevels.map((e) => DropdownMenuItem<String>(value: e, child: Text(kEffortLabels[e] ?? e, style: const TextStyle(fontSize: 13)))).toList(),
                            onChanged: (v) => _patch({'default_effort': v}),
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _sectionCard(c, 'Custom instructions', Icons.edit_note_rounded, [
                      Text('These instructions are added to the system prompt of every new conversation.', style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4)),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _instructionsCtl,
                        maxLines: 5,
                        minLines: 3,
                        decoration: const InputDecoration(hintText: 'e.g. I am a backend engineer. Prefer concise answers, TypeScript examples, and explain trade-offs.'),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text('${_instructionsCtl.text.length} chars', style: TextStyle(fontSize: 11.5, color: c.faint)),
                          const Spacer(),
                          FilledButton(
                            onPressed: _saving
                                ? null
                                : () async {
                                    setState(() => _saving = true);
                                    await _patch({'custom_instructions': _instructionsCtl.text}, toast: 'Instructions saved');
                                    if (mounted) setState(() => _saving = false);
                                  },
                            child: Text(_saving ? 'Saving…' : 'Save instructions'),
                          ),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _sectionCard(c, 'Tools & memory', Icons.extension_outlined, [
                      _row(c, 'Memory', 'Let Claude save and use memories across chats via the remember tool.', Switch(value: s.memoryEnabled, onChanged: (v) => _patch({'memory_enabled': v}, toast: v ? 'Memory enabled' : 'Memory disabled'))),
                      const _Gap(),
                      _row(c, 'Web fetch tool', 'Allow the built-in fetch_url tool to retrieve pages and convert them to text.', Switch(value: s.enableFetchUrl, onChanged: (v) => _patch({'enable_fetch_url': v}, toast: v ? 'fetch_url enabled' : 'fetch_url disabled'))),
                      const _Gap(),
                      _row(c, 'Show thinking', 'Display extended-thinking blocks in responses.', Switch(value: s.showThinking, onChanged: (v) => _patch({'show_thinking': v}))),
                      const _Gap(),
                      _row(c, 'Show tool details', 'Display tool calls and results in responses.', Switch(value: s.showToolDetails, onChanged: (v) => _patch({'show_tool_details': v}))),
                      const _Gap(),
                      _row(
                        c,
                        'Computer use',
                        'Let Claude see the screen and control the mouse, keyboard, clipboard and applications through the bundled Computer Use MCP server. Only chats set to Full access can use it; requires Python, Linux X11/XWayland or Windows.',
                        Switch(value: s.computerUseEnabled, onChanged: (v) => _toggleComputerUse(context, v)),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    _sectionCard(c, 'Backend', Icons.dns_outlined, [
                      _infoRow(c, 'Status', state.booted ? 'Connected' : 'Offline', color: state.booted ? c.success : c.danger),
                      _infoRow(c, 'Version', state.health['version'] ?? '—'),
                      _infoRow(c, 'API base URL', state.api.baseUrl),
                      _infoRow(c, 'Data directory', '${state.health['data_dir'] ?? '—'}'),
                      _infoRow(c, 'Providers', (state.health['providers'] as List?)?.join(', ') ?? 'anthropic, openai'),
                      const SizedBox(height: 8),
                      Text(
                        'The backend stores data in SQLite (WAL mode) and serves this UI plus the REST/SSE/WebSocket API. Incognito chats stay in memory and are never written to disk.',
                        style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.45),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _themeSwitch(BuildContext context, AppColors c, String value) {
    final options = [('light', 'Light', Icons.light_mode_outlined), ('dark', 'Dark', Icons.dark_mode_outlined), ('system', 'System', Icons.brightness_auto_outlined)];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: options.map((o) {
          final sel = value == o.$1;
          return InkWell(
            onTap: () => _patch({'theme': o.$1}),
            borderRadius: BorderRadius.circular(7),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(color: sel ? c.surface : Colors.transparent, borderRadius: BorderRadius.circular(7), boxShadow: sel ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08), blurRadius: 3, offset: const Offset(0, 1))] : null),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(o.$3, size: 14, color: sel ? c.accent : c.muted),
                  const SizedBox(width: 4),
                  Text(o.$2, style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: sel ? c.text : c.muted)),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _sectionCard(AppColors c, String title, IconData icon, List<Widget> children) {
    return CardBox(
      padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _row(AppColors c, String title, String subtitle, Widget trailing) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600, color: c.text)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.4)),
            ],
          ),
        ),
        const SizedBox(width: 14),
        trailing,
      ],
    );
  }

  Widget _infoRow(AppColors c, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 130, child: Text(label, style: TextStyle(fontSize: 12.8, color: c.muted))),
          Expanded(child: SelectableText(value, style: TextStyle(fontFamily: 'monospace', fontSize: 12.3, color: color ?? c.text, height: 1.4))),
        ],
      ),
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Divider(color: AppColors.of(context).border, height: 1));
  }
}
