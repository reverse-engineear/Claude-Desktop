import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart' show kMonoFallback;

class StylesTab extends StatefulWidget {
  const StylesTab({super.key, required this.state});

  final AppState state;

  @override
  State<StylesTab> createState() => _StylesTabState();
}

class _StylesTabState extends State<StylesTab> {
  bool _loading = true;
  String? _busyId;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_onState);
    _load();
  }

  @override
  void dispose() {
    state.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      await state.loadStyles();
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setDefault(StyleItem s) async {
    try {
      await state.updateSettings({'default_style': s.id});
      if (mounted) showToast(context, '${s.name} is now the default style');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final styles = state.styles;
    final defaultId = state.settings.defaultStyle;
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Styles change how Claude writes — from concise answers to detailed explanations. Pick a default style for new chats, or create your own reusable writing instructions.',
                style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _editStyle(context),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New style'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading && styles.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (styles.isEmpty)
          CardBox(
            child: EmptyState(
              icon: Icons.palette_outlined,
              title: 'No styles available',
              message: 'Create a custom style with instructions for how Claude should write.',
              action: FilledButton.icon(
                onPressed: () => _editStyle(context),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('New style'),
              ),
            ),
          )
        else
          ...styles.map((s) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _styleCard(context, c, s, isDefault: s.id == defaultId),
              )),
      ],
    );
  }

  Widget _styleCard(BuildContext context, AppColors c, StyleItem s, {required bool isDefault}) {
    final busy = _busyId == s.id;
    return CardBox(
      padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
      selected: isDefault,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: isDefault ? c.accentSoft : c.card, borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: Icon(Icons.palette_outlined, size: 18, color: isDefault ? c.accent : c.muted),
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
                        Text(s.name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text)),
                        if (s.builtin) Pill('Built-in', color: c.muted, fontSize: 10.5),
                        if (isDefault) Pill('Default', color: c.accent, icon: Icons.star_rounded, fontSize: 10.5),
                        if (!s.enabled) Pill('Disabled', color: c.warning, fontSize: 10.5),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s.description.isEmpty ? 'No description' : s.description,
                      style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                    ),
                    if (s.instructions.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                        child: Text(
                          s.instructions.trim(),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.8, height: 1.45, color: c.muted),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                tooltip: 'Style options',
                onSelected: (v) async {
                  if (v == 'view') {
                    await _viewStyle(context, s);
                  } else if (v == 'edit') {
                    await _editStyle(context, style: s);
                  } else if (v == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete style?'),
                        content: Text('Delete "${s.name}"? This cannot be undone.'),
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
                      setState(() => _busyId = s.id);
                      try {
                        await state.deleteStyle(s.id);
                        if (state.settings.defaultStyle == s.id) {
                          await state.updateSettings({'default_style': 'normal'});
                        }
                        if (mounted && context.mounted) showToast(context, 'Style deleted');
                      } catch (e) {
                        if (mounted && context.mounted) showToast(context, '$e', error: true);
                      } finally {
                        if (mounted) setState(() => _busyId = null);
                      }
                    }
                  }
                },
                itemBuilder: (ctx) => [
                  const PopupMenuItem(value: 'view', height: 36, child: Text('View instructions')),
                  const PopupMenuItem(value: 'edit', height: 36, child: Text('Edit')),
                  if (!s.builtin) const PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (s.instructions.trim().isNotEmpty)
                TextButton.icon(
                  onPressed: () => _viewStyle(context, s),
                  icon: const Icon(Icons.visibility_outlined, size: 15),
                  label: const Text('View instructions'),
                ),
              const Spacer(),
              if (!isDefault)
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _setDefault(s),
                  icon: busy
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                      : const Icon(Icons.star_outline_rounded, size: 15),
                  label: const Text('Set as default'),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 15, color: c.accent),
                      const SizedBox(width: 5),
                      Text('Active default', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.accent)),
                    ],
                  ),
                ),
              const SizedBox(width: 4),
              TextButton.icon(
                onPressed: () => _editStyle(context, style: s),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text('Edit'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _viewStyle(BuildContext context, StyleItem s) async {
    final c = AppColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.palette_outlined, size: 19, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(s.name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                    if (s.builtin) Pill('Built-in', color: c.muted, fontSize: 10.5),
                    const SizedBox(width: 6),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                decoration: BoxDecoration(color: c.card, border: Border.symmetric(horizontal: BorderSide(color: c.border))),
                child: Text(s.description.isEmpty ? 'No description' : s.description, style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: SizedBox(
                    width: double.infinity,
                    child: SelectableText(
                      s.instructions.trim().isEmpty ? 'No instructions provided.' : s.instructions,
                      style: TextStyle(fontSize: 13.2, height: 1.55, color: c.text),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editStyle(BuildContext context, {StyleItem? style}) async {
    final nameCtl = TextEditingController(text: style?.name ?? '');
    final descCtl = TextEditingController(text: style?.description ?? '');
    final instructionsCtl = TextEditingController(text: style?.instructions ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720, maxHeight: 700),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(style == null ? 'New style' : 'Edit style', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text))),
                      IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx, false)),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: nameCtl,
                          autofocus: style == null,
                          decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Technical writer'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: descCtl,
                          decoration: const InputDecoration(labelText: 'Description', hintText: 'Short summary shown in the style picker'),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text('Instructions', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                            const Spacer(),
                            Text('Injected into the system prompt', style: TextStyle(fontSize: 11.5, color: c.faint)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        TextField(
                          controller: instructionsCtl,
                          maxLines: 14,
                          minLines: 8,
                          style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, height: 1.5, color: c.text),
                          decoration: const InputDecoration(hintText: 'Write in a clear, friendly tone. Use short paragraphs and concrete examples…'),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Styles are saved on the engine and selected as the default for new chats.',
                          style: TextStyle(fontSize: 11.5, color: c.faint),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      const SizedBox(width: 4),
                      FilledButton(
                        onPressed: () {
                          if (nameCtl.text.trim().isEmpty) {
                            showToast(ctx, 'Style name is required', error: true);
                            return;
                          }
                          if (instructionsCtl.text.trim().isEmpty) {
                            showToast(ctx, 'Style instructions are required', error: true);
                            return;
                          }
                          Navigator.pop(ctx, true);
                        },
                        child: Text(style == null ? 'Create style' : 'Save changes'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (saved == true) {
      try {
        await state.saveStyle(
          id: style?.id,
          name: nameCtl.text.trim(),
          description: descCtl.text.trim(),
          instructions: instructionsCtl.text.trim(),
        );
        if (mounted && context.mounted) showToast(context, style == null ? 'Style created' : 'Style updated');
      } catch (e) {
        if (mounted && context.mounted) showToast(context, '$e', error: true);
      }
    }
  }
}
