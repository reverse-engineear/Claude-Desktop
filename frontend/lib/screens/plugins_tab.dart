import 'dart:convert';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../native_dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';

class PluginsTab extends StatefulWidget {
  const PluginsTab({super.key, required this.state});

  final AppState state;

  @override
  State<PluginsTab> createState() => _PluginsTabState();
}

class _PluginsTabState extends State<PluginsTab> {
  final TextEditingController _localPathCtl = TextEditingController();
  List<Map<String, dynamic>> _marketplaces = [];
  bool _loading = true;
  bool _installingLocal = false;
  bool _refreshingMarketplaces = false;
  final Set<String> _busyIds = {};

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_onState);
    _reload();
  }

  @override
  void dispose() {
    state.removeListener(_onState);
    _localPathCtl.dispose();
    super.dispose();
  }

  void _onState() {
    if (!mounted) return;
    final fromDir = _marketplacesFromDirectory();
    setState(() {
      if (_marketplaces.isEmpty && fromDir.isNotEmpty) _marketplaces = fromDir;
    });
  }

  Future<void> _reload() async {
    if (mounted) setState(() => _loading = true);
    try {
      await state.loadPlugins();
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
    await _loadMarketplaces();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadMarketplaces() async {
    final fromDir = _marketplacesFromDirectory();
    List<Map<String, dynamic>> fetched = [];
    try {
      final j = await state.api.get('/api/plugin-marketplaces');
      if (j is List) {
        fetched = j.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      } else if (j is Map && j['marketplaces'] is List) {
        fetched = (j['marketplaces'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    } catch (_) {
      // Older engines may not expose the standalone endpoint; fall back to the directory payload.
    }
    if (!mounted) return;
    setState(() {
      _marketplaces = fetched.isNotEmpty ? fetched : (fromDir.isNotEmpty ? fromDir : _marketplaces);
    });
  }

  List<Map<String, dynamic>> _marketplacesFromDirectory() {
    final raw = state.pluginDirectory['marketplaces'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  List<PluginInfo> _directoryEntries() {
    final out = <String, PluginInfo>{};
    void add(dynamic raw, {String marketplace = ''}) {
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            final m = Map<String, dynamic>.from(item);
            if (marketplace.isNotEmpty && '${m['marketplace'] ?? ''}'.isEmpty) m['marketplace'] = marketplace;
            final p = PluginInfo.fromJson(m);
            if (p.id.isNotEmpty) out.putIfAbsent(p.id, () => p);
          }
        }
      } else if (raw is Map) {
        for (final e in raw.entries) {
          if (e.value is Map) {
            final m = Map<String, dynamic>.from(e.value as Map);
            if ('${m['id'] ?? ''}'.isEmpty) m['id'] = '${e.key}';
            if (marketplace.isNotEmpty && '${m['marketplace'] ?? ''}'.isEmpty) m['marketplace'] = marketplace;
            final p = PluginInfo.fromJson(m);
            if (p.id.isNotEmpty) out.putIfAbsent(p.id, () => p);
          }
        }
      }
    }

    final dir = state.pluginDirectory;
    for (final k in ['bundled', 'plugins', 'catalog', 'directory', 'available', 'entries']) {
      add(dir[k]);
    }
    for (final k in ['marketplace_plugins', 'marketplacePlugins', 'marketplace_catalog', 'marketplace_entries']) {
      add(dir[k]);
    }
    final markets = _marketplaces.isNotEmpty ? _marketplaces : _marketplacesFromDirectory();
    for (final m in markets) {
      final name = '${m['name'] ?? m['id'] ?? ''}';
      add(m['plugins'] ?? m['catalog'] ?? m['entries'], marketplace: name);
    }
    return out.values.toList();
  }

  Future<void> _runId(String id, Future<void> Function() fn, {String? toast}) async {
    if (_busyIds.contains(id)) return;
    setState(() => _busyIds.add(id));
    try {
      await fn();
      if (toast != null && mounted) showToast(context, toast);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final installed = state.plugins;
    final directory = _directoryEntries();
    final installedIds = installed.map((p) => p.id).toSet();
    final markets = _marketplaces.isNotEmpty ? _marketplaces : _marketplacesFromDirectory();

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Plugins bundle connectors, tools, and extensions for Claude. Install from the directory, a marketplace, or a local folder / zip. Configure permissions and settings for every installed plugin.',
                style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: () => _reload(),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _editPlugin(context),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Add custom plugin'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Installed', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 8),
        if (_loading && installed.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (installed.isEmpty)
          CardBox(
            child: EmptyState(
              icon: Icons.extension_outlined,
              title: 'No plugins installed',
              message: 'Browse the directory below or install a plugin from a local folder or zip.',
              action: FilledButton.icon(
                onPressed: () => _editPlugin(context),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add custom plugin'),
              ),
            ),
          )
        else
          ...installed.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _installedCard(context, c, p),
              )),
        const SizedBox(height: 18),
        Text('Directory', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 4),
        Text('Bundled plugins and entries from your connected marketplaces.', style: TextStyle(fontSize: 12.5, color: c.muted)),
        const SizedBox(height: 10),
        if (directory.isEmpty)
          CardBox(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(child: Text('No catalog entries available.', style: TextStyle(fontSize: 13, color: c.faint))),
            ),
          )
        else
          ...directory.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _directoryCard(context, c, p, installedIds.contains(p.id)),
              )),
        const SizedBox(height: 18),
        Text('Install from local path', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
        const SizedBox(height: 4),
        Text('Install a plugin from a folder containing plugin.json / manifest.json, or a .zip archive.', style: TextStyle(fontSize: 12.5, color: c.muted)),
        const SizedBox(height: 10),
        CardBox(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _localPathCtl,
                  decoration: InputDecoration(
                    labelText: 'Local folder or zip path',
                    hintText: 'e.g. /home/me/plugins/my-plugin or C:\\plugins\\my-plugin.zip',
                    prefixIcon: const Icon(Icons.folder_open_rounded, size: 17),
                    suffixIcon: NativeDialogs.isSupported
                        ? PopupMenuButton<String>(
                            tooltip: 'Browse in File Explorer',
                            icon: const Icon(Icons.folder_open_rounded, size: 18),
                            onSelected: (v) => _browseLocalPath(folder: v == 'folder'),
                            itemBuilder: (ctx) => const [
                              PopupMenuItem(value: 'folder', height: 36, child: Text('Choose folder…')),
                              PopupMenuItem(value: 'file', height: 36, child: Text('Choose zip archive…')),
                            ],
                          )
                        : null,
                  ),
                  onSubmitted: (_) => _installLocal(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _installingLocal ? null : _installLocal,
                icon: _installingLocal
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(Icons.download_rounded, size: 16),
                label: Text(_installingLocal ? 'Installing…' : 'Install'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Text('Marketplaces', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: _refreshingMarketplaces ? null : _refreshMarketplaces,
              icon: _refreshingMarketplaces
                  ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.sync_rounded, size: 15),
              label: const Text('Refresh list'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _addMarketplace(context),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add marketplace'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (markets.isEmpty)
          CardBox(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(child: Text('No marketplaces configured. Add a marketplace URL to browse more plugins.', style: TextStyle(fontSize: 13, color: c.faint))),
            ),
          )
        else
          ...markets.map((m) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _marketplaceCard(context, c, m),
              )),
      ],
    );
  }

  Future<void> _refreshMarketplaces() async {
    setState(() => _refreshingMarketplaces = true);
    try {
      await state.loadPlugins();
      await _loadMarketplaces();
      if (mounted) showToast(context, 'Marketplaces updated');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _refreshingMarketplaces = false);
    }
  }

  Future<void> _browseLocalPath({required bool folder}) async {
    try {
      final path = folder
          ? await NativeDialogs.pickFolder(title: 'Select plugin folder')
          : await NativeDialogs.pickFile(
              title: 'Select plugin archive',
              filters: const ['Zip archives|*.zip', 'All files|*.*'],
            );
      if (!mounted || path == null || path.trim().isEmpty) return;
      setState(() {
        _localPathCtl.text = path.trim();
        _localPathCtl.selection = TextSelection.collapsed(offset: _localPathCtl.text.length);
      });
    } on MissingPluginException {
      if (mounted) showToast(context, 'File Explorer picker is not available here. Type the path instead.', error: true);
    } catch (e) {
      if (mounted) showToast(context, 'Could not open the picker: $e', error: true);
    }
  }

  Future<void> _installLocal() async {
    final path = _localPathCtl.text.trim();
    if (path.isEmpty) {
      showToast(context, 'Enter a folder or zip path', error: true);
      return;
    }
    setState(() => _installingLocal = true);
    try {
      await state.installPlugin(path: path);
      _localPathCtl.clear();
      if (mounted) showToast(context, 'Plugin installed');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _installingLocal = false);
    }
  }

  Widget _installedCard(BuildContext context, AppColors c, PluginInfo p) {
    return CardBox(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: p.enabled ? c.accentSoft : c.card, borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: Icon(_pluginIcon(p.icon), size: 18, color: p.enabled ? c.accent : c.faint),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(p.name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: p.enabled ? c.text : c.muted)),
                        Pill(p.category, color: c.accent, fontSize: 10.5),
                        Pill(p.source, color: c.faint, fontSize: 10.5),
                        if (!p.enabled) Pill('Disabled', color: c.warning, fontSize: 10.5),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      p.description.isEmpty ? 'No description' : p.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'v${p.version}${p.author.isNotEmpty ? ' · ${p.author}' : ''}${p.marketplace.isNotEmpty ? ' · ${p.marketplace}' : ''}',
                      style: TextStyle(fontSize: 11, color: c.faint),
                    ),
                    if (p.permissions.isNotEmpty) ...[
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 5,
                        runSpacing: 5,
                        children: p.permissions
                            .map((perm) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: c.border)),
                                  child: Text(perm, style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: c.muted)),
                                ))
                            .toList(),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: p.enabled,
                onChanged: _busyIds.contains('toggle-${p.id}')
                    ? null
                    : (v) => _runId('toggle-${p.id}', () => state.togglePlugin(p.id)),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                tooltip: 'Plugin options',
                onSelected: (v) async {
                  if (v == 'edit') {
                    await _editPlugin(context, plugin: p);
                  } else if (v == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete plugin?'),
                        content: Text('Delete "${p.name}"? This removes its configuration and cannot be undone.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: c.danger),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await _runId('delete-${p.id}', () => state.deletePlugin(p.id), toast: 'Plugin deleted');
                    }
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem(value: 'edit', height: 36, child: Text('Configure / Edit')),
                  PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _directoryCard(BuildContext context, AppColors c, PluginInfo p, bool installed) {
    final busy = _busyIds.contains('install-${p.id}');
    return CardBox(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
            alignment: Alignment.center,
            child: Icon(_pluginIcon(p.icon), size: 17, color: c.muted),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(p.name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text)),
                    Pill(p.category, color: c.accent, fontSize: 10.5),
                    Pill(p.source, color: c.faint, fontSize: 10.5),
                    if (p.marketplace.isNotEmpty) Pill(p.marketplace, color: c.muted, fontSize: 10.5),
                  ],
                ),
                const SizedBox(height: 3),
                Text(p.description.isEmpty ? 'No description' : p.description, style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
                const SizedBox(height: 4),
                Text(
                  'v${p.version}${p.author.isNotEmpty ? ' · ${p.author}' : ''}${p.permissions.isNotEmpty ? ' · ${p.permissions.join(', ')}' : ''}',
                  style: TextStyle(fontSize: 11, color: c.faint),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (installed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Pill('Installed', color: c.success, icon: Icons.check_circle_outline_rounded, fontSize: 11),
            )
          else
            FilledButton.icon(
              onPressed: busy
                  ? null
                  : () => _runId(
                        'install-${p.id}',
                        () => state.installPlugin(id: p.id),
                        toast: 'Installed ${p.name}',
                      ),
              icon: busy
                  ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.download_rounded, size: 15),
              label: Text(busy ? 'Installing…' : 'Install'),
            ),
        ],
      ),
    );
  }

  Widget _marketplaceCard(BuildContext context, AppColors c, Map<String, dynamic> m) {
    final id = '${m['id'] ?? m['name'] ?? m['url'] ?? ''}';
    final name = '${m['name'] ?? id}';
    final url = '${m['url'] ?? m['source'] ?? ''}';
    final count = m['plugin_count'] ?? m['plugins_count'] ?? (m['plugins'] is List ? (m['plugins'] as List).length : null);
    final enabled = m['enabled'] != false;
    final busy = _busyIds.contains('market-$id');
    return CardBox(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
            alignment: Alignment.center,
            child: Icon(Icons.storefront_outlined, size: 17, color: c.muted),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text)),
                    if (count != null) Pill('$count plugins', color: c.muted, fontSize: 10.5),
                    if (!enabled) Pill('Disabled', color: c.warning, fontSize: 10.5),
                  ],
                ),
                const SizedBox(height: 2),
                SelectableText(url, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted)),
                if ('${m['last_error'] ?? m['error'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('${m['last_error'] ?? m['error']}', style: TextStyle(fontSize: 11.5, color: c.danger)),
                  ),
                if ('${m['last_refreshed'] ?? m['updated_at'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('Updated ${relativeTime('${m['last_refreshed'] ?? m['updated_at']}')}', style: TextStyle(fontSize: 11, color: c.faint)),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Refresh marketplace',
            icon: busy
                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 1.8))
                : const Icon(Icons.refresh_rounded, size: 18),
            onPressed: busy
                ? null
                : () => _runId(
                      'market-$id',
                      () => state.refreshMarketplace(id),
                      toast: 'Refreshed $name',
                    ).then((_) => _loadMarketplaces()),
          ),
          IconButton(
            tooltip: 'Delete marketplace',
            icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.muted),
            onPressed: busy
                ? null
                : () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Remove marketplace?'),
                        content: Text('Remove "$name"? Installed plugins stay installed.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: c.danger),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Remove'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await _runId('market-$id', () => state.deleteMarketplace(id), toast: 'Marketplace removed');
                      await _loadMarketplaces();
                    }
                  },
          ),
        ],
      ),
    );
  }

  Future<void> _addMarketplace(BuildContext context) async {
    final nameCtl = TextEditingController();
    final urlCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: const Text('Add marketplace'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Marketplaces are JSON catalogs listing installable plugins. Enter a display name and the URL to the marketplace index.',
                  style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtl, autofocus: true, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Community plugins')),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtl,
                  decoration: const InputDecoration(labelText: 'Marketplace URL', hintText: 'https://example.com/marketplace.json'),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (nameCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Marketplace name is required', error: true);
                  return;
                }
                if (urlCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Marketplace URL is required', error: true);
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Add marketplace'),
            ),
          ],
        );
      },
    );
    if (ok == true) {
      try {
        await state.addMarketplace(nameCtl.text.trim(), urlCtl.text.trim());
        await _loadMarketplaces();
        if (mounted && context.mounted) showToast(context, 'Marketplace added');
      } catch (e) {
        if (mounted && context.mounted) showToast(context, '$e', error: true);
      }
    }
  }

  Future<void> _editPlugin(BuildContext context, {PluginInfo? plugin}) async {
    final nameCtl = TextEditingController(text: plugin?.name ?? '');
    final descCtl = TextEditingController(text: plugin?.description ?? '');
    final versionCtl = TextEditingController(text: plugin?.version ?? '1.0.0');
    final authorCtl = TextEditingController(text: plugin?.author ?? '');
    final permsCtl = TextEditingController(text: plugin?.permissions.join(', ') ?? '');
    final configCtl = TextEditingController(text: plugin == null ? '{}' : prettyJson(plugin.config));
    final categories = <String>['connector', 'skill', 'tool', 'style', 'theme', 'extension', 'other'];
    var category = plugin?.category.isNotEmpty == true ? plugin!.category : 'connector';
    if (!categories.contains(category)) categories.add(category);

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final c = AppColors.of(ctx);
          return AlertDialog(
            title: Text(plugin == null ? 'Add custom plugin' : 'Configure plugin'),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(controller: nameCtl, autofocus: plugin == null, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. My custom connector')),
                    const SizedBox(height: 12),
                    TextField(controller: descCtl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description', hintText: 'What does this plugin do?')),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: versionCtl, decoration: const InputDecoration(labelText: 'Version', hintText: '1.0.0'))),
                        const SizedBox(width: 10),
                        Expanded(child: TextField(controller: authorCtl, decoration: const InputDecoration(labelText: 'Author', hintText: 'Your name'))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey('plugin-cat-$category'),
                      initialValue: category,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: categories.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                      onChanged: (v) => setLocal(() => category = v ?? 'connector'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: permsCtl,
                      decoration: const InputDecoration(
                        labelText: 'Permissions (comma-separated)',
                        hintText: 'network, filesystem, clipboard',
                        prefixIcon: Icon(Icons.key_rounded, size: 17),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('Configuration (JSON)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                    const SizedBox(height: 5),
                    TextField(
                      controller: configCtl,
                      maxLines: 8,
                      minLines: 4,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
                      decoration: const InputDecoration(hintText: '{\n  "key": "value"\n}'),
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
                    showToast(ctx, 'Plugin name is required', error: true);
                    return;
                  }
                  final rawCfg = configCtl.text.trim();
                  if (rawCfg.isNotEmpty) {
                    try {
                      final decoded = jsonDecode(rawCfg);
                      if (decoded is! Map) {
                        showToast(ctx, 'Configuration must be a JSON object', error: true);
                        return;
                      }
                    } catch (e) {
                      showToast(ctx, 'Configuration is not valid JSON: $e', error: true);
                      return;
                    }
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(plugin == null ? 'Add plugin' : 'Save changes'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) return;

    Map<String, dynamic> config = {};
    if (configCtl.text.trim().isNotEmpty) {
      final decoded = jsonDecode(configCtl.text);
      if (decoded is Map) config = Map<String, dynamic>.from(decoded);
    }
    final permissions = permsCtl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final body = <String, dynamic>{
      'name': nameCtl.text.trim(),
      'description': descCtl.text.trim(),
      'version': versionCtl.text.trim().isEmpty ? '1.0.0' : versionCtl.text.trim(),
      'author': authorCtl.text.trim(),
      'category': category,
      'permissions': permissions,
      'config': config,
      if (plugin != null && plugin.icon.isNotEmpty) 'icon': plugin.icon,
    };
    try {
      await state.savePlugin(id: plugin?.id, body: body);
      if (mounted && context.mounted) showToast(context, plugin == null ? 'Plugin added' : 'Plugin updated');
    } catch (e) {
      if (mounted && context.mounted) showToast(context, '$e', error: true);
    }
  }

  static IconData _pluginIcon(String icon) {
    switch (icon.toLowerCase().trim()) {
      case 'search':
      case 'magnifying_glass':
        return Icons.search_rounded;
      case 'database':
      case 'storage':
        return Icons.storage_rounded;
      case 'cloud':
        return Icons.cloud_outlined;
      case 'code':
      case 'terminal':
        return Icons.terminal_rounded;
      case 'github':
        return Icons.code_rounded;
      case 'browser':
      case 'web':
        return Icons.public_rounded;
      case 'calendar':
        return Icons.calendar_today_outlined;
      case 'mail':
      case 'email':
        return Icons.mail_outline_rounded;
      case 'file':
      case 'filesystem':
        return Icons.folder_outlined;
      case 'chart':
      case 'analytics':
        return Icons.bar_chart_rounded;
      case 'image':
      case 'photo':
        return Icons.image_outlined;
      case 'chat':
      case 'message':
        return Icons.chat_bubble_outline_rounded;
      default:
        return Icons.extension_outlined;
    }
  }
}
