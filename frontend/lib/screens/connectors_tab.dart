import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart';
import 'models_tab.dart' show formatKeyValueLines, parseKeyValueLines;

class ConnectorsTab extends StatefulWidget {
  const ConnectorsTab({super.key});

  @override
  State<ConnectorsTab> createState() => _ConnectorsTabState();

  static Future<void> _importConfig(BuildContext context, AppState state) async {
    final ctl = TextEditingController(text: '{\n  "mcpServers": {\n    \n  }\n}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import MCP configuration'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Paste the "mcpServers" JSON used by Claude Desktop config files (claude_desktop_config.json).', style: TextStyle(fontSize: 12.5, color: AppColors.of(ctx).muted, height: 1.4)),
              const SizedBox(height: 10),
              TextField(controller: ctl, maxLines: 12, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
        ],
      ),
    );
    if (ok == true) {
      try {
        final imported = await state.importMcpConfig(ctl.text);
        if (context.mounted) showToast(context, imported.isEmpty ? 'No new servers were imported' : 'Imported ${imported.length} connector${imported.length == 1 ? '' : 's'}');
      } catch (e) {
        if (context.mounted) showToast(context, '$e', error: true);
      }
    }
  }

  static Future<void> _editServer(BuildContext context, AppState state, {McpServer? server}) async {
    final nameCtl = TextEditingController(text: server?.name ?? '');
    final cmdCtl = TextEditingController(text: server?.command ?? '');
    final argsCtl = TextEditingController(text: server?.args.join('\n') ?? '');
    final envCtl = TextEditingController(text: server?.env.entries.map((e) => '${e.key}=${e.value}').join('\n') ?? '');
    final urlCtl = TextEditingController(text: server?.url ?? '');
    final headersCtl = TextEditingController(text: formatKeyValueLines(server?.headers ?? const {}));
    String transport = server?.transport ?? 'stdio';
    bool enabled = server?.enabled ?? true;
    String argsMode = 'lines';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final c = AppColors.of(ctx);
          final isStdio = transport == 'stdio';
          return AlertDialog(
            title: Text(server == null ? 'Add MCP connector' : 'Edit MCP connector'),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. filesystem, github, demo-tools')),
                    const SizedBox(height: 12),
                    Text('Transport', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [('stdio', 'stdio (local process)'), ('http', 'HTTP (streamable)'), ('sse', 'HTTP + SSE')].map((t) {
                        final sel = transport == t.$1;
                        return InkWell(
                          onTap: () => setLocal(() => transport = t.$1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: sel ? c.accentSoft : c.card,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: sel ? c.accent : c.border),
                            ),
                            child: Text(t.$2, style: TextStyle(fontSize: 12.5, fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: sel ? c.accent : c.text)),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    if (isStdio) ...[
                      TextField(
                        controller: cmdCtl,
                        decoration: const InputDecoration(labelText: 'Command', hintText: 'python3, npx, uvx, /usr/local/bin/my-server'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text('Arguments', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                          const Spacer(),
                          _modeChip(ctx, c, 'One per line', argsMode == 'lines', () => setLocal(() => argsMode = 'lines')),
                          const SizedBox(width: 6),
                          _modeChip(ctx, c, 'JSON array', argsMode == 'json', () {
                            if (argsMode != 'json') {
                              final items = argsCtl.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
                              argsCtl.text = const JsonEncoder.withIndent('  ').convert(items);
                            }
                            setLocal(() => argsMode = 'json');
                          }),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: argsCtl,
                        maxLines: 4,
                        decoration: InputDecoration(hintText: argsMode == 'lines' ? '/path/to/server.py\n--flag\nvalue' : '["/path/to/server.py", "--flag"]'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: envCtl,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Environment variables (KEY=VALUE per line)', hintText: 'API_KEY=…\nDEBUG=1'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                      ),
                    ] else ...[
                      TextField(
                        controller: urlCtl,
                        decoration: const InputDecoration(labelText: 'Server URL', hintText: 'https://example.com/mcp'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: headersCtl,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Headers (KEY=VALUE per line)', hintText: 'Authorization=Bearer …'),
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Enabled', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
                              Text('Connect on startup and expose tools to chats', style: TextStyle(fontSize: 11.5, color: c.muted)),
                            ],
                          ),
                        ),
                        Switch(value: enabled, onChanged: (v) => setLocal(() => enabled = v)),
                      ],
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
                    showToast(ctx, 'Name is required', error: true);
                    return;
                  }
                  if (isStdio && cmdCtl.text.trim().isEmpty) {
                    showToast(ctx, 'Command is required for stdio transport', error: true);
                    return;
                  }
                  if (!isStdio && urlCtl.text.trim().isEmpty) {
                    showToast(ctx, 'URL is required for HTTP transport', error: true);
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(server == null ? 'Add connector' : 'Save changes'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != true) return;
    List<String> args;
    if (transport != 'stdio') {
      args = const [];
    } else if (argsMode == 'json') {
      try {
        final decoded = jsonDecode(argsCtl.text.trim().isEmpty ? '[]' : argsCtl.text);
        if (decoded is List) {
          args = decoded.map((e) => '$e').toList();
        } else {
          args = [argsCtl.text.trim()];
        }
      } catch (e) {
        if (context.mounted) showToast(context, 'Arguments are not valid JSON: $e', error: true);
        return;
      }
    } else {
      args = argsCtl.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    }
    final body = <String, dynamic>{
      'name': nameCtl.text.trim(),
      'transport': transport,
      'command': transport == 'stdio' ? cmdCtl.text.trim() : '',
      'args': args,
      'env': parseKeyValueLines(transport == 'stdio' ? envCtl.text : ''),
      'url': transport == 'stdio' ? '' : urlCtl.text.trim(),
      'headers': transport == 'stdio' ? <String, String>{} : parseKeyValueLines(headersCtl.text),
      'enabled': enabled,
    };
    try {
      if (server == null) {
        await state.createMcp(body);
      } else {
        await state.updateMcp(server.id, body);
      }
      if (context.mounted) showToast(context, server == null ? 'Connector added — connecting in the background' : 'Connector updated');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  static Widget _modeChip(BuildContext context, AppColors c, String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: selected ? c.accentSoft : c.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: selected ? c.accent : c.border)),
        child: Text(label, style: TextStyle(fontSize: 11, color: selected ? c.accent : c.muted, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _ConnectorsTabState extends State<ConnectorsTab> {
  bool _reloading = false;

  Future<void> _reloadMcp() async {
    if (_reloading) return;
    setState(() => _reloading = true);
    final state = AppScope.of(context, listen: false);
    try {
      await state.reloadMcp();
      if (mounted) showToast(context, 'MCP configuration reloaded');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Connect Model Context Protocol servers over stdio or HTTP/SSE. Their tools are exposed to Claude in every chat, alongside built-in workspace tools. After editing config files on disk, reload the MCP configuration to apply changes.',
                style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _reloading ? null : _reloadMcp,
                  icon: _reloading
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                      : const Icon(Icons.sync_rounded, size: 16),
                  label: Text(_reloading ? 'Reloading…' : 'Reload MCP'),
                ),
                OutlinedButton.icon(
                  onPressed: () => ConnectorsTab._importConfig(context, state),
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('Import JSON'),
                ),
                FilledButton.icon(
                  onPressed: () => ConnectorsTab._editServer(context, state),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('Add connector'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (state.mcpServers.isEmpty)
          CardBox(
            child: EmptyState(
              icon: Icons.hub_outlined,
              title: 'No MCP connectors',
              message: 'Add a stdio command like `npx -y @modelcontextprotocol/server-filesystem ~/Documents` or an HTTP endpoint.',
              action: FilledButton.icon(
                onPressed: () => ConnectorsTab._editServer(context, state),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add connector'),
              ),
            ),
          ),
        ...state.mcpServers.map((s) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _McpCard(server: s),
            )),
      ],
    );
  }
}

class _McpCard extends StatefulWidget {
  final McpServer server;

  const _McpCard({required this.server});

  @override
  State<_McpCard> createState() => _McpCardState();
}

class _McpCardState extends State<_McpCard> {
  bool _expanded = false;
  bool _busy = false;
  String _log = '';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final s = widget.server;
    final (statusColor, statusLabel) = switch (s.status) {
      'connected' => (c.success, 'Connected'),
      'connecting' => (c.warning, 'Connecting'),
      'error' => (c.danger, 'Error'),
      _ => (c.muted, s.enabled ? 'Disconnected' : 'Disabled'),
    };

    return CardBox(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                alignment: Alignment.center,
                child: Icon(
                  s.transport == 'stdio'
                      ? Icons.terminal_rounded
                      : (s.transport == 'sse' ? Icons.stream_rounded : Icons.cloud_outlined),
                  size: 18,
                  color: statusColor,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.text))),
                        const SizedBox(width: 8),
                        Pill(
                          s.transport == 'stdio' ? 'stdio' : (s.transport == 'sse' ? 'sse' : 'http'),
                          color: s.transport == 'sse' ? c.accent : c.muted,
                        ),
                        const SizedBox(width: 6),
                        Pill(statusLabel, color: statusColor, icon: s.status == 'connected' ? Icons.circle : (s.status == 'error' ? Icons.error_outline_rounded : null), fontSize: 10.5),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s.transport == 'stdio' ? [s.command, ...s.args].where((e) => e.isNotEmpty).join(' ') : s.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted),
                    ),
                  ],
                ),
              ),
              if (s.status == 'connected')
                _actionButton(
                  context,
                  icon: Icons.link_off_rounded,
                  label: 'Disconnect',
                  onTap: _busy
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          try {
                            await state.disconnectMcp(s.id);
                          } catch (e) {
                            if (context.mounted) showToast(context, '$e', error: true);
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                )
              else
                _actionButton(
                  context,
                  icon: Icons.link_rounded,
                  label: 'Connect',
                  onTap: _busy || !s.enabled
                      ? null
                      : () async {
                          setState(() {
                            _busy = true;
                            _log = '';
                          });
                          try {
                            await state.connectMcp(s.id);
                            final updated = state.mcpServers.where((x) => x.id == s.id).firstOrNull;
                            if (context.mounted) {
                              if (updated != null && updated.status == 'connected') {
                                showToast(context, 'Connected to ${s.name} · ${updated.tools.length} tools');
                              } else if (updated?.lastError != null) {
                                showToast(context, updated!.lastError!, error: true);
                              }
                            }
                          } catch (e) {
                            if (context.mounted) showToast(context, '$e', error: true);
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                tooltip: 'Connector options',
                onSelected: (v) async {
                  if (v == 'edit') {
                    await ConnectorsTab._editServer(context, state, server: s);
                  } else if (v == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete connector?'),
                        content: Text('Remove "${s.name}" and disconnect it?'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(style: FilledButton.styleFrom(backgroundColor: c.danger), onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (ok == true) {
                      try {
                        await state.deleteMcp(s.id);
                        if (context.mounted) showToast(context, 'Connector deleted');
                      } catch (e) {
                        if (context.mounted) showToast(context, '$e', error: true);
                      }
                    }
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem(value: 'edit', height: 36, child: Text('Edit connector')),
                  PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                ],
              ),
            ],
          ),
          if (s.lastError != null && s.lastError!.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.danger.withValues(alpha: 0.3))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: 15, color: c.danger),
                  const SizedBox(width: 7),
                  Expanded(child: SelectableText(s.lastError!, style: TextStyle(fontSize: 12, color: c.danger, height: 1.4))),
                ],
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              _stat(c, Icons.build_outlined, '${s.tools.length} tools'),
              const SizedBox(width: 8),
              _stat(c, Icons.dataset_outlined, '${s.resources.length} resources'),
              const SizedBox(width: 8),
              _stat(c, Icons.chat_outlined, '${s.prompts.length} prompts'),
              if (s.serverInfo != null && s.serverInfo!['name'] != null) ...[
                const SizedBox(width: 8),
                _stat(c, Icons.info_outline_rounded, '${s.serverInfo!['name']} ${s.serverInfo!['version'] ?? ''}'.trim()),
              ],
              const Spacer(),
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    children: [
                      Text(_expanded ? 'Hide details' : 'Details', style: TextStyle(fontSize: 12.5, color: c.muted, fontWeight: FontWeight.w500)),
                      RotatingChevron(expanded: _expanded, color: c.muted),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            Divider(color: c.border, height: 1),
            const SizedBox(height: 10),
            if (s.tools.isEmpty && s.resources.isEmpty && s.prompts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  s.status == 'connected' ? 'This server did not advertise any tools, resources, or prompts.' : 'Connect the server to list its tools, resources, and prompts.',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
              ),
            if (s.tools.isNotEmpty) ...[
              _subHeader(c, 'Tools'),
              ...s.tools.map((t) => _toolRow(context, state, c, t)),
            ],
            if (s.resources.isNotEmpty) ...[
              const SizedBox(height: 8),
              _subHeader(c, 'Resources'),
              ...s.resources.map((r) => _resourceRow(context, state, c, r)),
            ],
            if (s.prompts.isNotEmpty) ...[
              const SizedBox(height: 8),
              _subHeader(c, 'Prompts'),
              ...s.prompts.map((p) => _promptRow(context, state, c, p)),
            ],
            if (_log.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 10),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                constraints: const BoxConstraints(maxHeight: 240),
                decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                child: SingleChildScrollView(child: SelectableText(_log, style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: c.text))),
              ),
          ],
        ],
      ),
    );
  }

  Widget _actionButton(BuildContext context, {required IconData icon, required String label, VoidCallback? onTap}) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: onTap == null ? c.faint : c.muted),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: onTap == null ? c.faint : c.text)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stat(AppColors c, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: c.faint),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 12, color: c.muted)),
      ],
    );
  }

  Widget _subHeader(AppColors c, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5, top: 2),
      child: Text(title.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c.faint, letterSpacing: 0.6)),
    );
  }

  Widget _toolRow(BuildContext context, AppState state, AppColors c, Map<String, dynamic> t) {
    final name = '${t['name'] ?? ''}';
    final desc = '${t['description'] ?? ''}';
    final schema = t['input_schema'] ?? t['inputSchema'];
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
      child: Row(
        children: [
          Icon(Icons.build_outlined, size: 14, color: c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('mcp__${state.mcpServers.where((x) => x.id == widget.server.id).firstOrNull?.name ?? widget.server.name}__$name', style: TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w600, color: c.text)),
                if (desc.isNotEmpty) Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, color: c.muted, height: 1.35)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _runTool(context, state, name, schema),
            child: const Text('Run'),
          ),
        ],
      ),
    );
  }

  Widget _resourceRow(BuildContext context, AppState state, AppColors c, Map<String, dynamic> r) {
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
      child: Row(
        children: [
          Icon(Icons.dataset_outlined, size: 14, color: c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['name'] ?? r['uri'] ?? 'resource'}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                Text('${r['uri'] ?? ''}', overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: c.muted)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _readResource(context, state, '${r['uri'] ?? ''}'),
            child: const Text('Read'),
          ),
        ],
      ),
    );
  }

  Widget _promptRow(BuildContext context, AppState state, AppColors c, Map<String, dynamic> p) {
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
      child: Row(
        children: [
          Icon(Icons.chat_outlined, size: 14, color: c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p['name'] ?? 'prompt'}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                if ('${p['description'] ?? ''}'.isNotEmpty) Text('${p['description']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _getPrompt(context, state, p),
            child: const Text('Get'),
          ),
        ],
      ),
    );
  }

  Future<void> _runTool(BuildContext context, AppState state, String tool, dynamic schema) async {
    final argsCtl = TextEditingController(text: '{}');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Run $tool'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (schema != null)
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(color: AppColors.of(ctx).codeBg, borderRadius: BorderRadius.circular(8)),
                  child: SingleChildScrollView(
                    child: SelectableText(prettyJson(schema), style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11, color: AppColors.of(ctx).muted)),
                  ),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: argsCtl,
                maxLines: 5,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                decoration: const InputDecoration(labelText: 'Arguments (JSON object)', hintText: '{"key": "value"}'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, argsCtl.text), child: const Text('Run tool')),
        ],
      ),
    );
    if (result == null || !mounted) return;
    Map<String, dynamic> args;
    try {
      final decoded = jsonDecode(result.trim().isEmpty ? '{}' : result);
      args = decoded is Map ? Map<String, dynamic>.from(decoded) : {'value': decoded};
    } catch (e) {
      if (mounted) showToast(this.context, 'Arguments must be valid JSON: $e', error: true);
      return;
    }
    setState(() => _log = 'Calling $tool…');
    try {
      final res = await state.callMcpTool(widget.server.id, tool, args);
      final text = _mcpResultPreview(res);
      if (mounted) setState(() => _log = 'Tool: $tool\n\n$text');
      await state.loadMcp();
      if (mounted && context.mounted) {
        await _showToolResultDialog(context, tool, res);
      }
    } catch (e) {
      if (mounted) setState(() => _log = 'Tool: $tool\n\nError: $e');
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  Future<void> _showToolResultDialog(BuildContext context, String tool, Map<String, dynamic> res) async {
    final content = res['content'];
    final blocks = <Widget>[];
    if (content is List) {
      for (final item in content) {
        if (item is Map && '${item['type'] ?? ''}' == 'image') {
          final mime = '${item['mimeType'] ?? item['mime_type'] ?? 'image/png'}';
          var data = '${item['data'] ?? ''}'.trim();
          final comma = data.indexOf(',');
          if (data.startsWith('data:') && comma >= 0) data = data.substring(comma + 1);
          if (data.isEmpty) {
            blocks.add(_textBlock(context, '[image: $mime — no image data]', mono: true));
          } else {
            try {
              final bytes = base64Decode(data);
              blocks.add(Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.of(context).codeBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.of(context).border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, _) => Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text('[Unable to decode image: $mime]', style: TextStyle(fontSize: 12.5, color: AppColors.of(context).danger)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('$mime · ${bytes.length} bytes', style: TextStyle(fontSize: 11, color: AppColors.of(context).muted)),
                  ],
                ),
              ));
            } catch (e) {
              blocks.add(_textBlock(context, '[Invalid base64 image ($mime): $e]', mono: true));
            }
          }
        } else if (item is Map && '${item['type'] ?? ''}' == 'text' && item['text'] != null) {
          blocks.add(_textBlock(context, '${item['text']}'));
        } else if (item is Map && '${item['type'] ?? ''}' == 'resource' && item['resource'] is Map) {
          final resource = Map<String, dynamic>.from(item['resource'] as Map);
          final text = resource['text'];
          blocks.add(_textBlock(
            context,
            text != null ? '$text' : prettyJson(resource),
            mono: text == null,
          ));
        } else {
          blocks.add(_textBlock(context, item is String ? item : prettyJson(item), mono: true));
        }
      }
    } else {
      final text = content == null ? prettyJson(res) : (content is String ? content : prettyJson(content));
      blocks.add(_textBlock(context, text, mono: content != null && content is! String));
    }
    if (blocks.isEmpty) {
      blocks.add(_textBlock(context, prettyJson(res), mono: true));
    }

    final c = AppColors.of(context);
    final isError = res['isError'] == true || res['is_error'] == true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.build_outlined, size: 19, color: isError ? c.danger : c.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tool result · $tool',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text),
                      ),
                    ),
                    if (isError) Pill('Error', color: c.danger, fontSize: 10.5),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(height: 1, color: c.border),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: blocks,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 9, 10, 9),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                child: Row(
                  children: [
                    Expanded(child: Text('Returned by ${widget.server.name}', style: TextStyle(fontSize: 11.5, color: c.faint))),
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: prettyJson(res)));
                        if (ctx.mounted) showToast(ctx, 'Result copied');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text('Copy JSON'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _textBlock(BuildContext context, String text, {bool mono = false}) {
    final c = AppColors.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: mono ? c.codeBg : c.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: SelectableText(
        text,
        style: TextStyle(
          fontFamily: mono ? 'monospace' : null,
          fontFamilyFallback: mono ? kMonoFallback : null,
          fontSize: mono ? 12 : 13.2,
          height: 1.45,
          color: c.text,
        ),
      ),
    );
  }

  static String _mcpResultPreview(Map<String, dynamic> res) {
    final content = res['content'];
    if (content is List) {
      final parts = <String>[];
      for (final item in content) {
        if (item is Map && item['type'] == 'image') {
          final mime = item['mimeType'] ?? item['mime_type'] ?? 'image/png';
          parts.add('[image: $mime, ${'${item['data'] ?? ''}'.length} base64 chars]');
        } else {
          parts.add(prettyJson(item));
        }
      }
      return parts.join('\n');
    }
    return prettyJson(content ?? res);
  }

  Future<void> _readResource(BuildContext context, AppState state, String uri) async {
    setState(() => _log = 'Reading $uri…');
    try {
      final res = await state.readMcpResource(widget.server.id, uri);
      final contents = res['contents'];
      final buf = StringBuffer('Resource: $uri\n\n');
      if (contents is List) {
        for (final item in contents) {
          if (item is Map) {
            buf.writeln('[${item['mimeType'] ?? item['mime_type'] ?? 'text'}] ${item['uri'] ?? ''}');
            if (item['text'] != null) {
              buf.writeln(item['text']);
            } else if (item['blob'] != null) {
              buf.writeln('(base64 blob, ${'${item['blob']}'.length} chars)');
            }
            buf.writeln();
          }
        }
      } else {
        buf.writeln(prettyJson(res));
      }
      setState(() => _log = buf.toString());
    } catch (e) {
      setState(() => _log = 'Error reading $uri: $e');
    }
  }

  Future<void> _getPrompt(BuildContext context, AppState state, Map<String, dynamic> prompt) async {
    final name = '${prompt['name'] ?? ''}';
    final args = <String, dynamic>{};
    var ok = true;
    final argsList = prompt['arguments'];
    if (argsList is List && argsList.isNotEmpty) {
      final ctl = TextEditingController(text: '{}');
      final res = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Get prompt: $name'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Arguments: ${argsList.map((a) => a is Map ? '${a['name']}${a['required'] == true ? '*' : ''}' : '$a').join(', ')}', style: TextStyle(fontSize: 12.5, color: AppColors.of(ctx).muted)),
                const SizedBox(height: 8),
                TextField(controller: ctl, maxLines: 4, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5), decoration: const InputDecoration(labelText: 'Arguments (JSON object)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Get prompt')),
          ],
        ),
      );
      if (res == null) {
        ok = false;
      } else {
        try {
          final decoded = jsonDecode(res.trim().isEmpty ? '{}' : res);
          if (decoded is Map) args.addAll(Map<String, dynamic>.from(decoded));
        } catch (e) {
          ok = false;
          if (context.mounted) showToast(context, 'Arguments must be valid JSON: $e', error: true);
        }
      }
    }
    if (!ok || !mounted) return;
    setState(() => _log = 'Getting prompt $name…');
    try {
      final res = await state.getMcpPrompt(widget.server.id, name, args);
      final buf = StringBuffer('Prompt: $name\n\n');
      final messages = res['messages'];
      if (messages is List) {
        for (final m in messages) {
          if (m is Map) {
            final content = m['content'];
            buf.writeln('--- ${m['role'] ?? 'user'} ---');
            if (content is Map && content['text'] != null) {
              buf.writeln(content['text']);
            } else {
              buf.writeln(prettyJson(content));
            }
            buf.writeln();
          }
        }
      } else {
        buf.writeln(prettyJson(res));
      }
      setState(() => _log = buf.toString());
    } catch (e) {
      setState(() => _log = 'Error getting prompt $name: $e');
    }
  }
}
