import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class _CatalogPlugin {
  final String id;
  final String name;
  final String description;
  final String kind;
  final String author;
  final IconData icon;
  final Color color;

  const _CatalogPlugin({
    required this.id,
    required this.name,
    required this.description,
    required this.kind,
    required this.author,
    required this.icon,
    required this.color,
  });
}

const List<_CatalogPlugin> _popularPlugins = [
  _CatalogPlugin(
    id: 'google-sheets',
    name: 'Google Sheets',
    description: 'Read, analyze, and update your spreadsheets',
    kind: 'Connector',
    author: 'Google',
    icon: Icons.table_chart_rounded,
    color: Color(0xFF188038),
  ),
  _CatalogPlugin(
    id: 'microsoft-365',
    name: 'Microsoft 365',
    description: 'Connect your Outlook mail, calendar, and files to Claude',
    kind: 'Connector',
    author: 'Anthropic',
    icon: Icons.grid_view_rounded,
    color: Color(0xFFEA4335),
  ),
  _CatalogPlugin(
    id: 'canva',
    name: 'Canva',
    description: 'Search, create, autofill, and export Canva designs',
    kind: 'Connector',
    author: 'Canva',
    icon: Icons.auto_awesome_rounded,
    color: Color(0xFF00C4CC),
  ),
  _CatalogPlugin(
    id: 'slack',
    name: 'Slack',
    description: 'Send messages, create canvases, and fetch Slack data',
    kind: 'Connector',
    author: 'Slack',
    icon: Icons.tag_rounded,
    color: Color(0xFF611F69),
  ),
  _CatalogPlugin(
    id: 'notion',
    name: 'Notion',
    description: 'Connect your Notion workspace to search, update, and create pages',
    kind: 'Connector',
    author: 'Notion',
    icon: Icons.article_outlined,
    color: Color(0xFF1F1F1F),
  ),
  _CatalogPlugin(
    id: 'github',
    name: 'GitHub',
    description: 'Connect your GitHub account to give Claude access to your repositories',
    kind: 'Built-in integration',
    author: 'Anthropic',
    icon: Icons.code_rounded,
    color: Color(0xFF24292F),
  ),
  _CatalogPlugin(
    id: 'google-docs',
    name: 'Google Docs',
    description: 'Edit, comment on, and summarize your documents',
    kind: 'Connector',
    author: 'Google',
    icon: Icons.description_rounded,
    color: Color(0xFF4285F4),
  ),
  _CatalogPlugin(
    id: 'atlassian',
    name: 'Atlassian',
    description: 'Search, read and update Jira, Confluence, and Bitbucket',
    kind: 'Connector',
    author: 'Atlassian',
    icon: Icons.change_history_rounded,
    color: Color(0xFF0052CC),
  ),
  _CatalogPlugin(
    id: 'figma',
    name: 'Figma',
    description: 'Bring designs, frames, and components into your chats',
    kind: 'Connector',
    author: 'Figma',
    icon: Icons.palette_outlined,
    color: Color(0xFFA259FF),
  ),
  _CatalogPlugin(
    id: 'salesforce',
    name: 'Salesforce',
    description: 'Search and update records, reports, and dashboards',
    kind: 'Connector',
    author: 'Salesforce',
    icon: Icons.cloud_outlined,
    color: Color(0xFF00A1E0),
  ),
  _CatalogPlugin(
    id: 'google-drive',
    name: 'Google Drive',
    description: 'Search and read files from your Drive',
    kind: 'Connector',
    author: 'Google',
    icon: Icons.add_to_drive_outlined,
    color: Color(0xFF34A853),
  ),
  _CatalogPlugin(
    id: 'gmail',
    name: 'Gmail',
    description: 'Draft, search, and organize your email',
    kind: 'Connector',
    author: 'Google',
    icon: Icons.mail_outline_rounded,
    color: Color(0xFFEA4335),
  ),
  _CatalogPlugin(
    id: 'excel',
    name: 'Excel',
    description: 'Analyze and edit workbooks with Claude',
    kind: 'Connector',
    author: 'Microsoft',
    icon: Icons.table_view_rounded,
    color: Color(0xFF107C41),
  ),
  _CatalogPlugin(
    id: 'google-calendar',
    name: 'Google Calendar',
    description: 'Read and schedule events across your calendars',
    kind: 'Connector',
    author: 'Google',
    icon: Icons.calendar_month_rounded,
    color: Color(0xFF4285F4),
  ),
];

class PluginsView extends StatefulWidget {
  const PluginsView({super.key});

  @override
  State<PluginsView> createState() => _PluginsViewState();
}

class _PluginsViewState extends State<PluginsView> {
  final TextEditingController _searchCtl = TextEditingController();
  String _tab = 'All'; // All | Connectors | Skills

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final query = _searchCtl.text.trim().toLowerCase();
    final bundled = (state.pluginDirectory['bundled'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    List<Map<String, dynamic>> includedPlugins() {
      final installed = state.plugins.map((p) => p.id).toSet();
      var list = bundled.where((p) => installed.contains(p['id']) || p['category'] == 'skill' || p['id'] == 'computer-use' || p['id'] == 'github').toList();
      if (list.isEmpty) list = bundled.take(4).toList();
      if (_tab == 'Connectors') list = list.where((p) => p['category'] == 'connector' || p['category'] == 'extension').toList();
      if (_tab == 'Skills') list = list.where((p) => p['category'] == 'skill').toList();
      if (query.isNotEmpty) {
        list = list.where((p) => '${p['name'] ?? ''} ${p['description'] ?? ''}'.toLowerCase().contains(query)).toList();
      }
      return list;
    }

    final list = includedPlugins();
    final popular = _popularPlugins.where((p) {
      if (_tab == 'Skills') return false;
      if (query.isEmpty) return true;
      return p.name.toLowerCase().contains(query) || p.description.toLowerCase().contains(query) || p.author.toLowerCase().contains(query);
    }).toList();
    final summaryIds = bundled.take(4).map((p) => '${p['id'] ?? p['name']}'.replaceAll(' ', '-').toLowerCase()).toList();
    final extra = bundled.length > 4 ? bundled.length - 4 : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(30, 24, 30, 32),
            children: [
              Row(
                children: [
                  Text('Plugins', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w500, color: c.text, letterSpacing: -0.4, fontFamily: 'Georgia')),
                  const Spacer(),
                  PopupMenuButton<String>(
                    tooltip: 'More options',
                    icon: Icon(Icons.more_horiz_rounded, size: 20, color: c.muted),
                    onSelected: (v) {
                      if (v == 'customize') state.setCustomizeTab(2);
                      if (v == 'refresh') state.loadPlugins();
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(value: 'customize', height: 36, child: Text('Manage plugins')),
                      const PopupMenuItem(value: 'refresh', height: 36, child: Text('Refresh directory')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _searchCtl,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(fontSize: 13, color: c.text),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: c.card,
                          hintText: 'Search',
                          hintStyle: TextStyle(fontSize: 13, color: c.faint),
                          prefixIcon: Icon(Icons.search_rounded, size: 17, color: c.muted),
                          prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 34),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border.withValues(alpha: 0.7))),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border.withValues(alpha: 0.7))),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: c.border)),
                          contentPadding: const EdgeInsets.symmetric(vertical: 9),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final t in const ['All', 'Connectors', 'Skills'])
                          InkWell(
                            onTap: () => setState(() => _tab = t),
                            borderRadius: BorderRadius.circular(7),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                              decoration: BoxDecoration(
                                color: _tab == t ? c.surface : Colors.transparent,
                                borderRadius: BorderRadius.circular(7),
                                boxShadow: _tab == t ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4, offset: const Offset(0, 1))] : null,
                              ),
                              child: Text(t, style: TextStyle(fontSize: 12.5, fontWeight: _tab == t ? FontWeight.w600 : FontWeight.w500, color: _tab == t ? c.text : c.muted)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Filter plugins',
                    icon: Icon(Icons.filter_list_rounded, size: 18, color: c.muted),
                    onPressed: () => setState(() {}),
                  ),
                  const SizedBox(width: 2),
                  PopupMenuButton<String>(
                    tooltip: 'Add plugin',
                    offset: const Offset(0, 36),
                    color: c.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    onSelected: (v) => _onAdd(v, state),
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(value: 'create', height: 36, child: Text('Create plugin')),
                      const PopupMenuItem(value: 'upload', height: 36, child: Text('Upload plugin')),
                      const PopupMenuItem(value: 'marketplace', height: 36, child: Text('Add marketplace')),
                    ],
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      decoration: BoxDecoration(color: c.isDark ? c.accent : const Color(0xFF141413), borderRadius: BorderRadius.circular(10)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Add', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
                          SizedBox(width: 3),
                          Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Colors.white),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Text('Your plugins', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
                  const Spacer(),
                  InkWell(
                    onTap: () => state.setCustomizeTab(2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Show all', style: TextStyle(fontSize: 12.5, color: c.text)),
                        const SizedBox(width: 2),
                        Icon(Icons.arrow_forward_rounded, size: 14, color: c.text),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (list.isEmpty)
                Text(
                  summaryIds.isEmpty ? 'No plugins added yet.' : 'Included: ${summaryIds.join(', ')}${extra > 0 ? ' and $extra more' : ''}',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                )
              else ...[
                Text(
                  'Included: ${summaryIds.join(', ')}${extra > 0 ? ' and $extra more' : ''}',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in list.take(8))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border.withValues(alpha: 0.7))),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(p['category'] == 'skill' ? Icons.bolt_rounded : Icons.extension_outlined, size: 14, color: c.muted),
                            const SizedBox(width: 6),
                            Text('${p['name'] ?? p['id']}', style: TextStyle(fontSize: 12.5, color: c.text)),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 26),
              Row(
                children: [
                  Text('Popular plugins', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
                  const Spacer(),
                  InkWell(
                    onTap: () => setState(() => _searchCtl.clear()),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Show all', style: TextStyle(fontSize: 12.5, color: c.text)),
                        const SizedBox(width: 2),
                        Icon(Icons.arrow_forward_rounded, size: 14, color: c.text),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (popular.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text('No plugins match "$query".', style: TextStyle(fontSize: 13, color: c.muted)),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 720 ? 2 : 1;
                    const gap = 28.0;
                    final w = cols == 2 ? (constraints.maxWidth - gap) / 2 : constraints.maxWidth;
                    return Wrap(
                      spacing: gap,
                      runSpacing: 0,
                      children: [
                        for (final p in popular)
                          SizedBox(
                            width: w,
                            child: _PluginRow(
                              plugin: p,
                              onTap: () => _showPluginDialog(context, state, c, p),
                            ),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _onAdd(String action, AppState state) {
    state.setCustomizeTab(2);
  }

  Future<void> _showPluginDialog(BuildContext context, AppState state, AppColors c, _CatalogPlugin p) async {
    final dirMatch = ((state.pluginDirectory['bundled'] as List? ?? []).whereType<Map>()).where((e) => '${e['name']}'.toLowerCase().contains(p.name.toLowerCase()) || '${e['id']}' == p.id).firstOrNull;
    final installed = state.plugins.any((x) => x.id == p.id || (dirMatch != null && x.id == dirMatch['id']));
    final act = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            _BrandTile(plugin: p, size: 34),
            const SizedBox(width: 10),
            Expanded(child: Text(p.name, style: const TextStyle(fontSize: 18))),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.description, style: TextStyle(fontSize: 13.5, color: c.text, height: 1.45)),
              const SizedBox(height: 10),
              Text('${p.kind} · By ${p.author}', style: TextStyle(fontSize: 12, color: c.muted)),
              const SizedBox(height: 10),
              Text(
                dirMatch != null
                    ? 'This plugin is available in your local directory.'
                    : 'Connectors use OAuth in the official Claude app. In this local clone you can add a custom MCP connector from Customize → Connectors.',
                style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          FilledButton(
            onPressed: () {
              if (dirMatch != null) {
                Navigator.pop(ctx, 'install');
              } else {
                Navigator.pop(ctx, 'connectors');
              }
            },
            child: Text(dirMatch != null ? (installed ? 'Manage' : 'Add') : 'Open connectors'),
          ),
        ],
      ),
    );
    if (!context.mounted || act == null) return;
    if (act == 'install' && dirMatch != null) {
      state.setCustomizeTab(2);
    } else if (act == 'connectors') {
      state.setCustomizeTab(1);
    }
  }
}

class _PluginRow extends StatelessWidget {
  final _CatalogPlugin plugin;
  final VoidCallback onTap;

  const _PluginRow({required this.plugin, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: hovering ? c.card.withValues(alpha: 0.55) : Colors.transparent,
          border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.65))),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _BrandTile(plugin: plugin, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(plugin.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.verified_outlined, size: 14, color: c.muted),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(plugin.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.35)),
                  const SizedBox(height: 4),
                  Text('${plugin.kind}  ·  By ${plugin.author}', style: TextStyle(fontSize: 11.8, color: c.faint)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandTile extends StatelessWidget {
  final _CatalogPlugin plugin;
  final double size;

  const _BrandTile({required this.plugin, this.size = 32});

  @override
  Widget build(BuildContext context) {
    // Microsoft 365 renders as a four-color square, like the official list.
    if (plugin.id == 'microsoft-365') {
      const colors = [Color(0xFFF25022), Color(0xFF7FBA00), Color(0xFF00A4EF), Color(0xFFFFB900)];
      return SizedBox(
        width: size,
        height: size,
        child: Padding(
          padding: EdgeInsets.all(size * 0.12),
          child: Wrap(
            spacing: size * 0.06,
            runSpacing: size * 0.06,
            children: [
              for (final col in colors)
                Container(width: size * 0.34, height: size * 0.34, decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(2))),
            ],
          ),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: plugin.color, borderRadius: BorderRadius.circular(size * 0.24)),
      alignment: Alignment.center,
      child: Icon(plugin.icon, size: size * 0.54, color: Colors.white),
    );
  }
}
