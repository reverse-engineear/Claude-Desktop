import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import 'common.dart';
import 'markdown_view.dart';
import 'workspace_common.dart';

class WorkspacePreviewTab extends StatefulWidget {
  final String path;
  final List<String> files;
  final String? selectedPath;
  final int refreshToken;

  const WorkspacePreviewTab({
    super.key,
    required this.path,
    required this.files,
    this.selectedPath,
    this.refreshToken = 0,
  });

  @override
  State<WorkspacePreviewTab> createState() => _WorkspacePreviewTabState();
}

class _WorkspacePreviewTabState extends State<WorkspacePreviewTab> {
  String? _currentPath;
  String? _loadedPath;
  Map<String, dynamic>? _data;
  bool _loading = false;
  String? _error;
  int _req = 0;

  bool _openingPath = false;
  String? _pathOpenInfo;
  bool? _pathOpenOk;

  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _titleController = TextEditingController(text: 'Preview');
  String _language = 'html';
  bool _composerOpen = false;
  bool _openingCode = false;
  String? _renderOpenInfo;
  bool? _renderOpenOk;

  bool _didInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      _syncSelection();
    }
  }

  @override
  void didUpdateWidget(covariant WorkspacePreviewTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _req++;
      _currentPath = null;
      _loadedPath = null;
      _data = null;
      _error = null;
      _loading = false;
      _pathOpenInfo = null;
      _pathOpenOk = null;
      _renderOpenInfo = null;
      _renderOpenOk = null;
      _syncSelection();
      return;
    }
    if (oldWidget.refreshToken != widget.refreshToken) {
      _syncSelection(force: true);
      return;
    }
    if (oldWidget.selectedPath != widget.selectedPath) {
      if (widget.selectedPath != null && widget.selectedPath!.isNotEmpty) {
        _loadPreview(widget.selectedPath!);
      } else {
        _currentPath = null;
        _syncSelection();
      }
      return;
    }
    if (!identical(oldWidget.files, widget.files)) {
      _syncSelection();
    }
  }

  @override
  void dispose() {
    _req++;
    _codeController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  String? _pickDefault() {
    final files = widget.files;
    if (files.isEmpty) return null;
    String? indexBest;
    for (final f in files) {
      final base = wsBaseName(f).toLowerCase();
      if (base == 'index.html' || base == 'index.htm') {
        if (indexBest == null || wsRelPath(widget.path, f).length < wsRelPath(widget.path, indexBest).length) {
          indexBest = f;
        }
      }
    }
    if (indexBest != null) return indexBest;
    for (final f in files) {
      final base = wsBaseName(f).toLowerCase();
      if (base.startsWith('readme') && wsIsMarkdown(f)) return f;
    }
    for (final f in files) {
      if (wsIsHtml(f)) return f;
    }
    for (final f in files) {
      if (wsIsMarkdown(f)) return f;
    }
    return files.first;
  }

  void _syncSelection({bool force = false}) {
    final selected = widget.selectedPath;
    String? target;
    if (selected != null && selected.isNotEmpty) {
      target = selected;
    } else if (_currentPath != null && (widget.files.contains(_currentPath) || widget.files.isEmpty)) {
      target = _currentPath;
    } else {
      target = _pickDefault();
    }
    if (target == null) {
      _req++;
      if (mounted) {
        setState(() {
          _currentPath = null;
          _loadedPath = null;
          _data = null;
          _error = null;
          _loading = false;
        });
      }
      return;
    }
    if (force || target != _loadedPath || _data == null || _error != null) {
      _loadPreview(target);
    } else if (target != _currentPath) {
      setState(() => _currentPath = target);
    }
  }

  Future<void> _loadPreview(String path) async {
    if (path.isEmpty) return;
    final req = ++_req;
    setState(() {
      _currentPath = path;
      _loading = true;
      _error = null;
      _pathOpenInfo = null;
      _pathOpenOk = null;
      if (_loadedPath != path) _data = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.workspacePreview(path);
      if (!mounted || req != _req) return;
      setState(() {
        _data = res;
        _loadedPath = path;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || req != _req) return;
      setState(() {
        _loading = false;
        _loadedPath = path;
        _data = null;
        _error = '$e';
      });
    }
  }

  String _openInfoFrom(Map<String, dynamic> res) {
    final opened = wsBool(res['opened']);
    final filePath = wsStr(res['file_path']);
    final url = wsStr(res['url']);
    final target = filePath.isNotEmpty ? filePath : url;
    if (target.isNotEmpty) {
      return opened ? 'Opened in default app:\n$target' : 'Saved preview (auto-open failed):\n$target';
    }
    return opened ? 'Opened in default app.' : 'Saved preview, but it could not be opened automatically.';
  }

  Future<void> _openPath(String path) async {
    if (_openingPath || path.isEmpty) return;
    setState(() {
      _openingPath = true;
      _pathOpenInfo = null;
      _pathOpenOk = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.openPreview(path: path);
      if (!mounted) return;
      final ok = wsBool(res['opened']);
      setState(() {
        _openingPath = false;
        _pathOpenInfo = _openInfoFrom(res);
        _pathOpenOk = ok;
      });
      showToast(context, ok ? 'Opened ${wsBaseName(path)} in default app' : 'Preview saved, but could not auto-open');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _openingPath = false;
        _pathOpenInfo = '$e';
        _pathOpenOk = false;
      });
      showToast(context, '$e', error: true);
    }
  }

  Future<void> _openCodePreview() async {
    if (_openingCode) return;
    final content = _codeController.text;
    if (content.trim().isEmpty) {
      showToast(context, 'Enter some code or markup to preview', error: true);
      return;
    }
    final title = _titleController.text.trim().isEmpty ? 'Preview' : _titleController.text.trim();
    setState(() {
      _openingCode = true;
      _renderOpenInfo = null;
      _renderOpenOk = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.openPreview(content: content, language: _language, title: title);
      if (!mounted) return;
      final ok = wsBool(res['opened']);
      setState(() {
        _openingCode = false;
        _renderOpenInfo = _openInfoFrom(res);
        _renderOpenOk = ok;
      });
      showToast(context, ok ? 'Preview opened in default app' : 'Preview saved, but could not auto-open');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _openingCode = false;
        _renderOpenInfo = '$e';
        _renderOpenOk = false;
      });
      showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final current = _currentPath;
    final hasCurrent = current != null && current.isNotEmpty;
    final dropdownValue = hasCurrent && widget.files.contains(current) ? current : null;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
          decoration: BoxDecoration(color: c.surface, border: Border(bottom: BorderSide(color: c.border))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.visibility_outlined, size: 15, color: c.accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      hasCurrent ? wsRelPath(widget.path, current) : 'Preview',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, fontWeight: FontWeight.w700, color: c.text),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: dropdownValue,
                    isExpanded: true,
                    isDense: true,
                    dropdownColor: c.surface,
                    icon: Icon(Icons.expand_more_rounded, size: 18, color: c.muted),
                    hint: Text(widget.files.isEmpty ? 'No files in workspace' : 'Select a file to preview', style: TextStyle(fontSize: 11.5, color: c.faint)),
                    style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.5, color: c.text),
                    items: widget.files
                        .map((f) => DropdownMenuItem<String>(
                              value: f,
                              child: Text(wsRelPath(widget.path, f), overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null && v != _currentPath) {
                        _loadPreview(v);
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 7),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    minimumSize: const Size(0, 32),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: !hasCurrent || _openingPath ? null : () => _openPath(current),
                  icon: _openingPath
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.open_in_new_rounded, size: 14),
                  label: const Text('Open in default browser'),
                ),
              ),
              if (_pathOpenInfo != null) ...[
                const SizedBox(height: 6),
                _openInfoBox(_pathOpenInfo!, _pathOpenOk, c),
              ],
            ],
          ),
        ),
        Expanded(child: _previewBody(c)),
        _composer(c),
      ],
    );
  }

  Widget _previewBody(AppColors c) {
    if (_currentPath == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.preview_outlined, size: 28, color: c.faint),
              const SizedBox(height: 10),
              Text('No file to preview', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.muted)),
              const SizedBox(height: 5),
              Text(
                widget.files.isEmpty ? 'Create a file in the Files tab or render code below.' : 'Select a file to preview its contents.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: c.faint, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _data == null) {
      return const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 26, color: c.danger),
              const SizedBox(height: 8),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.danger, height: 1.4)),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _currentPath == null ? null : () => _loadPreview(_currentPath!),
                icon: const Icon(Icons.refresh_rounded, size: 14),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final data = _data;
    if (data == null) {
      return const SizedBox.shrink();
    }
    return _renderData(c, data, _currentPath!);
  }

  Widget _metaBar(AppColors c, {required IconData icon, required String title, String? detail, List<Widget> pills = const []}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(color: c.card, border: Border(bottom: BorderSide(color: c.border))),
      child: Row(
        children: [
          Icon(icon, size: 14, color: c.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.text)),
                if (detail != null && detail.isNotEmpty)
                  Text(detail, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: c.faint)),
              ],
            ),
          ),
          ...pills,
        ],
      ),
    );
  }

  Widget _renderData(AppColors c, Map<String, dynamic> data, String path) {
    final kind = wsStr(data['kind'], 'text');
    final mime = wsStr(data['mime'], 'text/plain');
    final size = wsInt(data['size']);
    final content = wsStr(data['content']);
    final truncated = wsBool(data['truncated']);
    final base = wsBaseName(path);

    if (kind == 'image') {
      if (mime.contains('svg') || wsIsSvg(path)) {
        String text = '';
        try {
          text = utf8.decode(base64Decode(wsStr(data['data_base64'])));
        } catch (_) {
          text = content;
        }
        return _codeSummary(
          c,
          title: 'SVG image',
          detail: '$base · ${wsFormatBytes(size)} · $mime',
          content: text,
          renderable: true,
          path: path,
        );
      }
      final b64 = wsStr(data['data_base64']);
      Widget image;
      try {
        final bytes = base64Decode(b64);
        image = InteractiveViewer(
          minScale: 0.25,
          maxScale: 6,
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => Text('Could not display image', style: TextStyle(fontSize: 12, color: c.danger)),
          ),
        );
      } catch (_) {
        image = Text('Could not decode image data', style: TextStyle(fontSize: 12, color: c.danger));
      }
      return Column(
        children: [
          _metaBar(c, icon: Icons.image_outlined, title: base, detail: '${wsFormatBytes(size)} · $mime'),
          Expanded(
            child: Container(
              width: double.infinity,
              color: c.codeBg,
              alignment: Alignment.center,
              child: Padding(padding: const EdgeInsets.all(10), child: image),
            ),
          ),
        ],
      );
    }

    if (kind == 'pdf') {
      return Column(
        children: [
          _metaBar(c, icon: Icons.picture_as_pdf_outlined, title: base, detail: '${wsFormatBytes(size)} · $mime'),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border)),
                      child: Icon(Icons.picture_as_pdf_outlined, size: 25, color: c.danger),
                    ),
                    const SizedBox(height: 10),
                    Text('PDF document', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text)),
                    const SizedBox(height: 4),
                    Text('${wsFormatBytes(size)} · $mime', style: TextStyle(fontSize: 11, color: c.faint)),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _openingPath ? null : () => _openPath(path),
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('Open PDF'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (kind == 'binary') {
      return Column(
        children: [
          _metaBar(c, icon: Icons.data_object_rounded, title: base, detail: '${wsFormatBytes(size)} · $mime'),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.insert_drive_file_outlined, size: 30, color: c.faint),
                    const SizedBox(height: 8),
                    Text('Binary file — no inline preview', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                    const SizedBox(height: 4),
                    Text('${wsFormatBytes(size)} · $mime', style: TextStyle(fontSize: 11, color: c.faint)),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _openingPath ? null : () => _openPath(path),
                      icon: const Icon(Icons.open_in_new_rounded, size: 14),
                      label: const Text('Open externally'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    // Text / code previews
    if (wsIsMarkdown(path)) {
      return Column(
        children: [
          _metaBar(c, icon: Icons.article_outlined, title: 'Markdown', detail: '${wsFormatBytes(size)} · rendered'),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MarkdownView(content, compact: true),
                  if (truncated) _truncatedNote(c),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (wsIsHtml(path)) {
      return _codeSummary(
        c,
        title: 'HTML document',
        detail: '$base · ${wsFormatBytes(size)} · $mime',
        content: content,
        renderable: true,
        path: path,
        truncated: truncated,
      );
    }

    return _codeSummary(
      c,
      title: '${wsExt(path).isEmpty ? 'Text' : wsExt(path).toUpperCase()} file',
      detail: '$base · ${wsFormatBytes(size)} · $mime',
      content: content,
      renderable: wsBool(data['renderable']),
      path: path,
      truncated: truncated,
    );
  }

  Widget _truncatedNote(AppColors c) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text('File was truncated for preview.', style: TextStyle(fontSize: 10.5, color: c.warning)),
    );
  }

  Widget _codeSummary(
    AppColors c, {
    required String title,
    required String detail,
    required String content,
    required bool renderable,
    required String path,
    bool truncated = false,
  }) {
    final lines = content.isEmpty ? 1 : content.split('\n').length;
    const displayCap = 20000;
    final clipped = content.length > displayCap;
    final shown = clipped ? '${content.substring(0, displayCap)}\n…' : content;
    return Column(
      children: [
        _metaBar(
          c,
          icon: Icons.code_rounded,
          title: title,
          detail: '$lines line${lines == 1 ? '' : 's'} · ${wsFormatBytes(content.length)}${renderable ? ' · renderable' : ''}',
          pills: [
            if (renderable) Pill('browser', color: c.accent, fontSize: 10),
          ],
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                color: c.surface,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        renderable ? 'Code summary — open in a browser for the rendered result.' : 'Read-only preview of file contents.',
                        style: TextStyle(fontSize: 11, color: c.muted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        minimumSize: const Size(0, 28),
                        textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                      onPressed: _openingPath ? null : () => _openPath(path),
                      icon: const Icon(Icons.open_in_new_rounded, size: 12),
                      label: const Text('Open'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: c.codeBg,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SelectableText(
                        shown.isEmpty ? '(empty file)' : shown,
                        style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.8, height: 1.5, color: c.text),
                      ),
                    ),
                  ),
                ),
              ),
              if (clipped || truncated)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  color: c.card,
                  child: Text(
                    clipped ? 'Display truncated at $displayCap characters for performance. Open externally for the full file.' : 'File is large; preview was truncated by the engine.',
                    style: TextStyle(fontSize: 10.5, color: c.warning),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _openInfoBox(String info, bool? ok, AppColors c) {
    final color = ok == true ? c.success : (ok == false ? c.warning : c.muted);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withValues(alpha: 0.3))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ok == true ? Icons.check_circle_outline_rounded : (ok == false ? Icons.info_outline_rounded : Icons.info_outline_rounded), size: 13, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(
              info,
              style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 10.3, height: 1.35, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _composer(AppColors c) {
    return Container(
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.border))),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 14, color: c.accent),
              const SizedBox(width: 5),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    minimumSize: const Size(0, 26),
                    alignment: Alignment.centerLeft,
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () => setState(() => _composerOpen = !_composerOpen),
                  child: Text('Render code preview'),
                ),
              ),
              Icon(Icons.expand_less_rounded, size: 18, color: _composerOpen ? c.accent : c.faint),
            ],
          ),
          if (_composerOpen) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _titleController,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      hintText: 'Title',
                      contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  height: 33,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _language,
                      isDense: true,
                      dropdownColor: c.surface,
                      icon: Icon(Icons.expand_more_rounded, size: 16, color: c.muted),
                      style: TextStyle(fontSize: 11.5, color: c.text),
                      items: const ['html', 'svg', 'markdown', 'text']
                          .map((l) => DropdownMenuItem<String>(
                                value: l,
                                child: Text(l == 'markdown' ? 'Markdown' : l.toUpperCase(), style: const TextStyle(fontSize: 11.5)),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _language = v);
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _codeController,
              maxLines: 5,
              minLines: 3,
              style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.8, height: 1.45, color: c.text),
              decoration: InputDecoration(
                hintText: _language == 'svg'
                    ? '<svg viewBox="0 0 100 100">…</svg>'
                    : _language == 'markdown'
                        ? '# Hello\n\nMarkdown preview…'
                        : _language == 'text'
                            ? 'Plain text preview…'
                            : '<!doctype html>\n<h1>Hello</h1>',
                contentPadding: const EdgeInsets.all(9),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Opens the rendered result in your default browser.',
                    style: TextStyle(fontSize: 10.3, color: c.faint, height: 1.3),
                  ),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    minimumSize: const Size(0, 34),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: _openingCode ? null : _openCodePreview,
                  icon: _openingCode
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.open_in_new_rounded, size: 14),
                  label: const Text('Open'),
                ),
              ],
            ),
            if (_renderOpenInfo != null) ...[
              const SizedBox(height: 6),
              _openInfoBox(_renderOpenInfo!, _renderOpenOk, c),
            ],
          ],
        ],
      ),
    );
  }
}
