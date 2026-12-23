import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart';

class ArtifactsView extends StatefulWidget {
  const ArtifactsView({super.key});

  @override
  State<ArtifactsView> createState() => _ArtifactsViewState();
}

class _ArtifactsViewState extends State<ArtifactsView> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final artifacts = state.artifacts;
    final selected = artifacts.where((a) => a.id == _selectedId).firstOrNull ?? (artifacts.isNotEmpty ? artifacts.first : null);

    return Column(
      children: [
        SectionHeader(
          title: 'Artifacts',
          subtitle: 'Code blocks and generated files extracted from your conversations.',
          actions: [
            OutlinedButton.icon(
              onPressed: () async {
                await state.loadArtifacts();
                if (context.mounted) showToast(context, 'Artifacts refreshed');
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
        Expanded(
          child: artifacts.isEmpty
              ? EmptyState(
                  icon: Icons.widgets_outlined,
                  title: 'No artifacts yet',
                  message: 'When Claude responds with a fenced code block (HTML, SVG, code, Markdown, and more), it is collected here automatically.',
                  action: FilledButton.icon(
                    onPressed: () {
                      state.setSection('chat');
                      state.startNewChat();
                    },
                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                    label: const Text('Start a chat'),
                  ),
                )
              : Row(
                  children: [
                    Container(
                      width: 310,
                      decoration: BoxDecoration(border: Border(right: BorderSide(color: c.border))),
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                        itemCount: artifacts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final a = artifacts[index];
                          final active = selected?.id == a.id;
                          return HoverBuilder(
                            onTap: () => setState(() => _selectedId = a.id),
                            builder: (context, hovering) => Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: active ? c.cardHover : (hovering ? c.card : Colors.transparent),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: active ? c.accent.withValues(alpha: 0.4) : Colors.transparent),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                                    alignment: Alignment.center,
                                    child: Icon(_iconFor(a.language), size: 15, color: c.accent),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
                                        const SizedBox(height: 2),
                                        Text(
                                          a.conversationTitle.isEmpty ? a.language : '${a.language.isEmpty ? 'code' : a.language} · ${a.conversationTitle}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: c.muted),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: selected == null
                          ? const SizedBox.shrink()
                          : _preview(context, state, c, selected),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _preview(BuildContext context, AppState state, AppColors c, Artifact a) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
                    const SizedBox(height: 3),
                    Text(
                      '${a.language.isEmpty ? 'code' : a.language} · ${a.code.split('\n').length} lines · ${formatDate(a.createdAt)}${a.conversationTitle.isEmpty ? '' : ' · from "${a.conversationTitle}"'}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: c.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: a.code));
                  showToast(context, 'Artifact copied');
                },
                icon: const Icon(Icons.content_copy_rounded, size: 15),
                label: const Text('Copy'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => state.openConversation(a.conversationId),
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: const Text('Open chat'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
            child: Container(
              decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(13), border: Border.all(color: c.border)),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: SelectableText(
                    a.code,
                    style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, height: 1.55, color: c.text),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  IconData _iconFor(String lang) {
    final l = lang.toLowerCase();
    if (l == 'html' || l == 'xml' || l == 'svg') return Icons.language_rounded;
    if (l == 'dart' || l == 'rust' || l == 'python' || l == 'js' || l == 'ts' || l == 'javascript' || l == 'typescript') return Icons.code_rounded;
    if (l == 'markdown' || l == 'md' || l == 'txt') return Icons.article_outlined;
    if (l == 'json' || l == 'yaml' || l == 'yml' || l == 'toml') return Icons.data_object_rounded;
    if (l == 'sql') return Icons.storage_rounded;
    if (l == 'bash' || l == 'sh' || l == 'shell') return Icons.terminal_rounded;
    if (l == 'css' || l == 'scss') return Icons.palette_outlined;
    return Icons.widgets_outlined;
  }
}
