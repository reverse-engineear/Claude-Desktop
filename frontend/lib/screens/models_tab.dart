import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

Map<String, String> parseKeyValueLines(String raw) {
  final out = <String, String>{};
  for (final line in raw.split('\n')) {
    final t = line.trim();
    if (t.isEmpty || t.startsWith('#')) continue;
    final idx = t.indexOf('=');
    if (idx <= 0) continue;
    out[t.substring(0, idx).trim()] = t.substring(idx + 1).trim();
  }
  return out;
}

String formatKeyValueLines(Map<String, String> map) => map.entries.map((e) => '${e.key}=${e.value}').join('\n');

class ModelsTab extends StatelessWidget {
  const ModelsTab({super.key, required this.onEditEndpoint});

  final void Function(AppState state, {EndpointView? endpoint}) onEditEndpoint;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Connect Anthropic and OpenAI-compatible endpoints. The engine streams responses, thinking, and tool calls from each endpoint.',
                style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: () => onEditEndpoint(state),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Add endpoint'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 16, color: c.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'API keys are stored locally in the engine database. Use an Anthropic API key for the Messages API, or any OpenAI-compatible key / local server (no key required for most local models). OAuth tokens can be pasted as the API key when supported by the provider.',
                  style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.4),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (state.endpoints.isEmpty)
          CardBox(
            child: EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'No endpoints',
              message: 'Add an Anthropic API endpoint or any OpenAI-compatible server (OpenAI, OpenRouter, Ollama, LM Studio, vLLM…).',
              action: FilledButton.icon(
                onPressed: () => onEditEndpoint(state),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add endpoint'),
              ),
            ),
          ),
        ...state.endpoints.map((ep) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _EndpointCard(endpoint: ep, onEdit: () => onEditEndpoint(state, endpoint: ep)),
            )),
        const SizedBox(height: 8),
        if (state.models.isNotEmpty) ...[
          Text('Available models', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
          const SizedBox(height: 4),
          Text('Pick any of these from the model menu in the chat composer.', style: TextStyle(fontSize: 12.5, color: c.muted)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: state.models.map((m) {
              final selected = state.selectedEndpointId == m.endpointId && state.selectedModel == m.id;
              return HoverBuilder(
                onTap: () {
                  state.selectModel(m);
                  showToast(context, 'Using ${m.name}');
                },
                builder: (context, hovering) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: selected ? c.accentSoft : (hovering ? c.cardHover : c.surface),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: selected ? c.accent : c.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(m.provider == 'anthropic' ? Icons.auto_awesome_rounded : Icons.memory_rounded, size: 14, color: selected ? c.accent : c.muted),
                      const SizedBox(width: 6),
                      Text(m.name, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                      const SizedBox(width: 6),
                      Text(m.endpointName, style: TextStyle(fontSize: 11, color: c.faint)),
                      if (selected) ...[const SizedBox(width: 5), Icon(Icons.check_rounded, size: 14, color: c.accent)],
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }
}

class _EndpointCard extends StatefulWidget {
  final EndpointView endpoint;
  final VoidCallback onEdit;

  const _EndpointCard({required this.endpoint, required this.onEdit});

  @override
  State<_EndpointCard> createState() => _EndpointCardState();
}

class _EndpointCardState extends State<_EndpointCard> {
  bool _testing = false;
  bool _refreshing = false;
  Map<String, dynamic>? _testResult;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final ep = widget.endpoint;
    final providerColor = ep.isAnthropic ? c.accent : c.success;
    return CardBox(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: providerColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                alignment: Alignment.center,
                child: Icon(ep.isAnthropic ? Icons.auto_awesome_rounded : Icons.memory_rounded, size: 19, color: providerColor),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: Text(ep.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.text))),
                        const SizedBox(width: 8),
                        Pill(ep.isAnthropic ? 'Anthropic Messages API' : 'OpenAI-compatible', color: providerColor),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(ep.baseUrl, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, size: 19, color: c.muted),
                tooltip: 'Endpoint options',
                onSelected: (v) async {
                  if (v == 'edit') widget.onEdit();
                  if (v == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete endpoint?'),
                        content: Text('Remove "${ep.name}"? Existing chats keep their history, but new messages will need another endpoint.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(style: FilledButton.styleFrom(backgroundColor: c.danger), onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (ok == true) {
                      try {
                        await state.deleteEndpoint(ep.id);
                        if (context.mounted) showToast(context, 'Endpoint deleted');
                      } catch (e) {
                        if (context.mounted) showToast(context, '$e', error: true);
                      }
                    }
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem(value: 'edit', height: 36, child: Text('Edit endpoint')),
                  PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _meta(c, Icons.key_rounded, ep.hasApiKey ? 'API key ${ep.apiKeyHint.isEmpty ? 'saved' : '· ${ep.apiKeyHint}'}' : 'No API key'),
              _meta(c, Icons.list_alt_rounded, '${ep.models.length} model${ep.models.length == 1 ? '' : 's'}'),
              if (ep.defaultModel != null && ep.defaultModel!.isNotEmpty) _meta(c, Icons.star_outline_rounded, 'Default: ${ep.defaultModel}'),
              if (ep.headers.isNotEmpty) _meta(c, Icons.http_rounded, '${ep.headers.length} custom header${ep.headers.length == 1 ? '' : 's'}'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _testing
                    ? null
                    : () async {
                        setState(() {
                          _testing = true;
                          _testResult = null;
                        });
                        try {
                          final res = await state.testEndpoint(ep.id);
                          if (mounted) setState(() => _testResult = res);
                        } catch (e) {
                          if (mounted) setState(() => _testResult = {'ok': false, 'message': '$e'});
                        } finally {
                          if (mounted) setState(() => _testing = false);
                        }
                      },
                icon: _testing ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8)) : const Icon(Icons.wifi_tethering_rounded, size: 15),
                label: Text(_testing ? 'Testing…' : 'Test connection'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _refreshing
                    ? null
                    : () async {
                        setState(() => _refreshing = true);
                        try {
                          await state.refreshEndpointModels(ep.id);
                          if (context.mounted) showToast(context, 'Models refreshed');
                        } catch (e) {
                          if (context.mounted) showToast(context, '$e', error: true);
                        } finally {
                          if (mounted) setState(() => _refreshing = false);
                        }
                      },
                icon: _refreshing ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8)) : const Icon(Icons.refresh_rounded, size: 15),
                label: Text(_refreshing ? 'Refreshing…' : 'Refresh models'),
              ),
              const Spacer(),
              TextButton.icon(onPressed: widget.onEdit, icon: const Icon(Icons.edit_outlined, size: 15), label: const Text('Edit')),
            ],
          ),
          if (_testResult != null)
            Container(
              margin: const EdgeInsets.only(top: 11),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_testResult!['ok'] == true ? c.success : c.danger).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: (_testResult!['ok'] == true ? c.success : c.danger).withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_testResult!['ok'] == true ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded, size: 16, color: _testResult!['ok'] == true ? c.success : c.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText('${_testResult!['message'] ?? ''}', style: TextStyle(fontSize: 12.5, color: c.text, height: 1.4)),
                        if (_testResult!['url'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: SelectableText('${_testResult!['url']}', style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: c.muted)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _meta(AppColors c, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(7), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: c.muted),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: 12, color: c.muted, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

Future<void> showEndpointEditor(BuildContext context, AppState state, {EndpointView? endpoint}) async {
  final nameCtl = TextEditingController(text: endpoint?.name ?? '');
  final urlCtl = TextEditingController(text: endpoint?.baseUrl ?? 'https://api.anthropic.com');
  final keyCtl = TextEditingController();
  final modelsCtl = TextEditingController(text: endpoint?.models.join(', ') ?? '');
  final headersCtl = TextEditingController(text: formatKeyValueLines(endpoint?.headers ?? const {}));
  String provider = endpoint?.provider ?? 'anthropic';
  String defaultModel = endpoint?.defaultModel ?? '';
  bool showKey = false;

  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: Text(endpoint == null ? 'Add endpoint' : 'Edit endpoint'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _providerOption(
                          ctx,
                          c,
                          title: 'Anthropic',
                          subtitle: 'Messages API + SSE streaming',
                          icon: Icons.auto_awesome_rounded,
                          selected: provider == 'anthropic',
                          onTap: () {
                            setLocal(() {
                              provider = 'anthropic';
                              if (urlCtl.text == 'https://api.openai.com/v1' || urlCtl.text.isEmpty) urlCtl.text = 'https://api.anthropic.com';
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _providerOption(
                          ctx,
                          c,
                          title: 'OpenAI-compatible',
                          subtitle: 'OpenAI, OpenRouter, Ollama, vLLM…',
                          icon: Icons.memory_rounded,
                          selected: provider == 'openai',
                          onTap: () {
                            setLocal(() {
                              provider = 'openai';
                              if (urlCtl.text == 'https://api.anthropic.com' || urlCtl.text.isEmpty) urlCtl.text = 'https://api.openai.com/v1';
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Display name', hintText: 'e.g. Anthropic (personal key)')),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtl,
                    decoration: InputDecoration(
                      labelText: 'Base URL',
                      hintText: provider == 'anthropic' ? 'https://api.anthropic.com' : 'https://api.openai.com/v1  or  http://localhost:11434/v1',
                    ),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: (provider == 'anthropic'
                            ? [
                                ('Anthropic', 'https://api.anthropic.com'),
                              ]
                            : [
                                ('OpenAI', 'https://api.openai.com/v1'),
                                ('OpenRouter', 'https://openrouter.ai/api/v1'),
                                ('Ollama', 'http://localhost:11434/v1'),
                                ('LM Studio', 'http://localhost:1234/v1'),
                              ])
                        .map((preset) => InkWell(
                              onTap: () => setLocal(() => urlCtl.text = preset.$2),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: c.border)),
                                child: Text(preset.$1, style: TextStyle(fontSize: 11.5, color: c.muted)),
                              ),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtl,
                    obscureText: !showKey,
                    decoration: InputDecoration(
                      labelText: 'API key',
                      hintText: endpoint?.hasApiKey == true ? 'Leave blank to keep the saved key (${endpoint!.apiKeyHint})' : provider == 'anthropic' ? 'sk-ant-…' : 'sk-… (optional for local servers)',
                      suffixIcon: IconButton(
                        icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                        onPressed: () => setLocal(() => showKey = !showKey),
                      ),
                    ),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: modelsCtl,
                    decoration: const InputDecoration(
                      labelText: 'Models (comma-separated)',
                      hintText: 'claude-opus-5-6, claude-sonnet-5-6, …',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  if (modelsCtl.text.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Default model', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: modelsCtl.text
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .map((m) => InkWell(
                                onTap: () => setLocal(() => defaultModel = m),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: defaultModel == m ? c.accentSoft : c.card,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(color: defaultModel == m ? c.accent : c.border),
                                  ),
                                  child: Text(m, style: TextStyle(fontSize: 11.5, color: defaultModel == m ? c.accent : c.text, fontWeight: FontWeight.w600)),
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: headersCtl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Extra headers (KEY=VALUE per line, optional)', hintText: 'HTTP-Referer=https://myapp.example\nX-Title=My App'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (nameCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Display name is required', error: true);
                  return;
                }
                if (urlCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Base URL is required', error: true);
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(endpoint == null ? 'Add endpoint' : 'Save changes'),
            ),
          ],
        );
      },
    ),
  );

  if (saved != true) return;
  final models = modelsCtl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  final dm = defaultModel.isNotEmpty && models.contains(defaultModel) ? defaultModel : (models.isNotEmpty ? models.first : null);
  final body = <String, dynamic>{
    'name': nameCtl.text.trim(),
    'provider': provider,
    'base_url': urlCtl.text.trim(),
    if (keyCtl.text.trim().isNotEmpty) 'api_key': keyCtl.text.trim(),
    'models': models,
    'default_model': ?dm,
    'headers': parseKeyValueLines(headersCtl.text),
  };
  try {
    await state.saveEndpoint(id: endpoint?.id, body: body);
    if (context.mounted) showToast(context, endpoint == null ? 'Endpoint added' : 'Endpoint updated');
    if (endpoint == null) {
      // Offer to discover models right away.
      final created = state.endpoints.where((e) => e.name == nameCtl.text.trim()).firstOrNull;
      if (created != null && models.isEmpty) {
        try {
          await state.refreshEndpointModels(created.id);
          if (context.mounted) showToast(context, 'Discovered ${state.models.where((m) => m.endpointId == created.id).length} models');
        } catch (_) {
          // User can refresh manually from the endpoint card.
        }
      }
    }
  } catch (e) {
    if (context.mounted) showToast(context, '$e', error: true);
  }
}

Widget _providerOption(BuildContext context, AppColors c, {required String title, required String subtitle, required IconData icon, required bool selected, required VoidCallback onTap}) {
  return HoverBuilder(
    onTap: onTap,
    builder: (context, hovering) => AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: selected ? c.accentSoft : (hovering ? c.card : c.surface),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: selected ? c.accent : c.border, width: selected ? 1.5 : 1),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: selected ? c.accent : c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
                Text(subtitle, style: TextStyle(fontSize: 11, color: c.muted, height: 1.3)),
              ],
            ),
          ),
          if (selected) Icon(Icons.check_circle_rounded, size: 16, color: c.accent),
        ],
      ),
    ),
  );
}
