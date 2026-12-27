import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../theme.dart';

// ---------------------------------------------------------------------------
// Safe JSON / path / formatting helpers shared by the workspace widgets
// ---------------------------------------------------------------------------

String wsStr(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  if (v is String) return v;
  return '$v';
}

int wsInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

bool wsBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == 'true' || v == '1';
  return fallback;
}

Map<String, dynamic> wsMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> wsMapList(dynamic v) {
  if (v is List) {
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
  return <Map<String, dynamic>>[];
}

String wsExt(String path) {
  final name = wsBaseName(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1);
}

String wsBaseName(String path) {
  final parts = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
  return parts.isEmpty ? path : parts.last;
}

bool wsIsRasterImage(String path) {
  return const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'ico', 'bmp'}.contains(wsExt(path));
}

bool wsIsImageExt(String path) {
  return const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'ico', 'bmp', 'svg'}.contains(wsExt(path));
}

bool wsIsSvg(String path) => wsExt(path) == 'svg';

bool wsIsMarkdown(String path) {
  return const {'md', 'markdown', 'mdx'}.contains(wsExt(path));
}

bool wsIsHtml(String path) {
  return const {'html', 'htm'}.contains(wsExt(path));
}

String _sepFor(String root) {
  if (root.contains('\\')) return '\\';
  return '/';
}

/// Resolves a user-entered path against [root]. Absolute inputs are returned
/// unchanged; relative inputs are joined onto the workspace root.
String wsResolvePath(String root, String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return root;
  final isAbs = RegExp(r'^(?:[A-Za-z]:[\\/]|/|\\\\)').hasMatch(trimmed);
  if (isAbs) return trimmed;
  final sep = _sepFor(root);
  final cleanRoot = root.replaceAll(RegExp(r'[\\/]+$'), '');
  final rel = trimmed
      .replaceAll(RegExp(r'[\\/]+'), sep)
      .replaceAll(RegExp('^${RegExp.escape(sep)}+'), '');
  return '$cleanRoot$sep$rel';
}

/// Returns [path] relative to [root] when it lives inside it, otherwise [path].
String wsRelPath(String root, String path) {
  if (root.isEmpty) return path;
  final normPath = path.replaceAll('\\', '/');
  final normRoot = root.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final prefix = '${normRoot.toLowerCase()}/';
  if (normPath.toLowerCase().startsWith(prefix)) {
    return normPath.substring(prefix.length);
  }
  return path;
}

String wsParentPath(String path) {
  final norm = path.replaceAll('\\', '/');
  final idx = norm.lastIndexOf('/');
  if (idx <= 0) return '';
  return path.substring(0, idx);
}

String wsFormatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String wsFormatDuration(int ms) {
  if (ms < 1000) return '${ms}ms';
  return '${(ms / 1000).toStringAsFixed(2)}s';
}

/// Extracts a useful message from git/terminal style JSON responses.
String wsGitMessage(Map<String, dynamic> res, [String fallback = 'Git command failed']) {
  final stderr = wsStr(res['stderr']).trim();
  if (stderr.isNotEmpty) return stderr;
  final stdout = wsStr(res['stdout']).trim();
  if (stdout.isNotEmpty) return stdout;
  return fallback;
}

// ---------------------------------------------------------------------------
// Small shared dialogs
// ---------------------------------------------------------------------------

/// Prompts for a single line of text. Returns the trimmed text or null.
Future<String?> wsPromptText(
  BuildContext context, {
  required String title,
  String? hint,
  String? helper,
  String? label,
  String? initial,
  String confirmLabel = 'OK',
  bool allowEmpty = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _WsPromptDialog(
      title: title,
      hint: hint,
      helper: helper,
      label: label,
      initial: initial,
      confirmLabel: confirmLabel,
      allowEmpty: allowEmpty,
    ),
  );
}

class _WsPromptDialog extends StatefulWidget {
  final String title;
  final String? hint;
  final String? helper;
  final String? label;
  final String? initial;
  final String confirmLabel;
  final bool allowEmpty;

  const _WsPromptDialog({
    required this.title,
    this.hint,
    this.helper,
    this.label,
    this.initial,
    required this.confirmLabel,
    required this.allowEmpty,
  });

  @override
  State<_WsPromptDialog> createState() => _WsPromptDialogState();
}

class _WsPromptDialogState extends State<_WsPromptDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty && !widget.allowEmpty) return;
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.helper != null && widget.helper!.isNotEmpty) ...[
              Text(widget.helper!, style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _controller,
              autofocus: true,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: widget.hint,
                labelText: widget.label,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Future<bool> wsConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
}) async {
  final c = AppColors.of(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(message, style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.5)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: c.danger, foregroundColor: Colors.white) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result == true;
}

/// Shows a read-only monospace text dialog (git log, remotes, etc.).
Future<void> wsShowOutputDialog(
  BuildContext context, {
  required String title,
  required String text,
  String emptyMessage = 'Nothing to show.',
  String copyLabel = 'Copy',
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final c = AppColors.of(ctx);
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
                child: Row(
                  children: [
                    Expanded(child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text))),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Copied to clipboard'), duration: Duration(seconds: 1)));
                      },
                      icon: const Icon(Icons.content_copy_rounded, size: 15),
                      label: Text(copyLabel),
                    ),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Divider(height: 1, color: c.border),
              Flexible(
                child: text.trim().isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(emptyMessage, style: TextStyle(fontSize: 13, color: c.faint)),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: SizedBox(
                          width: double.infinity,
                          child: SelectableText(
                            text,
                            style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.55, color: c.text),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
