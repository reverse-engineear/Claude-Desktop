import 'dart:convert';
import 'dart:io' show Platform, Process, ProcessResult;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import 'common.dart';

const List<String> kMonoFallback = ['DejaVu Sans Mono', 'Menlo', 'Consolas', 'Courier New', 'monospace'];

/// Opens an external URL in the operating system's default browser.
///
/// Falls back to copying the link on the web (where `dart:io` is unavailable)
/// and shows a SnackBar when the URL cannot be opened.
Future<void> openExternalUrl(BuildContext context, String rawUrl) async {
  var url = rawUrl.trim();
  if (url.startsWith('<') && url.endsWith('>') && url.length > 2) {
    url = url.substring(1, url.length - 1).trim();
  }
  if (url.isEmpty) return;
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(url)) {
    url = 'https://$url';
  }
  final uri = Uri.tryParse(url);
  if (uri == null || !const {'http', 'https', 'mailto'}.contains(uri.scheme.toLowerCase())) {
    if (context.mounted) showToast(context, 'Unsupported link: $rawUrl', error: true);
    return;
  }
  if (kIsWeb) {
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } catch (_) {}
    if (context.mounted) showToast(context, 'Link copied — paste it in your browser: $url');
    return;
  }
  try {
    ProcessResult result;
    if (Platform.isWindows) {
      result = await Process.run('cmd', ['/C', 'start', '', url]);
    } else if (Platform.isMacOS) {
      result = await Process.run('open', [url]);
    } else if (Platform.isLinux) {
      result = await Process.run('xdg-open', [url]);
    } else {
      if (context.mounted) showToast(context, 'Opening links is not supported on this platform', error: true);
      return;
    }
    if (result.exitCode != 0 && context.mounted) {
      showToast(context, 'Could not open link (exit ${result.exitCode}): $url', error: true);
    }
  } catch (e) {
    if (context.mounted) showToast(context, 'Could not open link: $e', error: true);
  }
}

bool _isWordChar(String ch) => RegExp(r'[A-Za-z0-9]').hasMatch(ch);

/// Strips an optional markdown title and angle brackets from a link target.
String _cleanUrl(String raw) {
  var s = raw.trim();
  final titleMatch = RegExp(r'''^(\S+)(?:\s+["'].*["'])?$''').firstMatch(s);
  if (titleMatch != null) s = titleMatch.group(1)!;
  if (s.startsWith('<') && s.endsWith('>') && s.length > 2) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

TextSpan _linkSpan(
  String label,
  String url,
  TextStyle base,
  AppColors c,
  void Function(String url) onOpen,
  List<TapGestureRecognizer> recognizers,
) {
  final recognizer = TapGestureRecognizer()..onTap = () => onOpen(url);
  recognizers.add(recognizer);
  return TextSpan(
    text: label,
    style: base.copyWith(
      color: c.accent,
      decoration: TextDecoration.underline,
      decorationColor: c.accent.withValues(alpha: 0.6),
    ),
    recognizer: recognizer,
    mouseCursor: SystemMouseCursors.click,
  );
}

List<InlineSpan> _inlineSpans(
  String text,
  TextStyle base,
  AppColors c, {
  required void Function(String url) onOpen,
  required List<TapGestureRecognizer> recognizers,
}) {
  final spans = <InlineSpan>[];
  final buf = StringBuffer();
  void flush() {
    if (buf.isNotEmpty) {
      spans.add(TextSpan(text: buf.toString(), style: base));
      buf.clear();
    }
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '\\' && i + 1 < text.length && r'\`*_{}[]()#+-.!~<>'.contains(text[i + 1])) {
      buf.write(text[i + 1]);
      i += 2;
      continue;
    }
    if (ch == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i) {
        flush();
        final code = text.substring(i + 1, end);
        spans.add(TextSpan(
          text: code,
          style: base.copyWith(
            fontFamily: 'monospace',
            fontFamilyFallback: kMonoFallback,
            fontSize: (base.fontSize ?? 14) * 0.92,
            backgroundColor: c.codeBg,
          ),
        ));
        i = end + 1;
        continue;
      }
    }
    if (text.startsWith('**', i) || text.startsWith('__', i)) {
      final marker = text.substring(i, i + 2);
      final end = text.indexOf(marker, i + 2);
      if (end > i + 1) {
        flush();
        spans.addAll(_inlineSpans(
          text.substring(i + 2, end),
          base.copyWith(fontWeight: FontWeight.w700, color: c.text),
          c,
          onOpen: onOpen,
          recognizers: recognizers,
        ));
        i = end + 2;
        continue;
      }
    }
    if (text.startsWith('~~', i)) {
      final end = text.indexOf('~~', i + 2);
      if (end > i + 1) {
        flush();
        spans.addAll(_inlineSpans(
          text.substring(i + 2, end),
          base.copyWith(decoration: TextDecoration.lineThrough),
          c,
          onOpen: onOpen,
          recognizers: recognizers,
        ));
        i = end + 2;
        continue;
      }
    }
    if (ch == '*' || ch == '_') {
      if (ch == '_' && i > 0 && i + 1 < text.length && _isWordChar(text[i - 1]) && _isWordChar(text[i + 1])) {
        buf.write(ch);
        i++;
        continue;
      }
      var end = -1;
      var j = i + 1;
      if (j < text.length && text[j] != ' ' && text[j] != ch) {
        while (j < text.length) {
          if (text[j] == ch && text[j - 1] != ' ' && text[j - 1] != r'\') {
            end = j;
            break;
          }
          if (text[j] == '\n') break;
          j++;
        }
      }
      if (end > i + 1) {
        flush();
        spans.addAll(_inlineSpans(
          text.substring(i + 1, end),
          base.copyWith(fontStyle: FontStyle.italic, color: base.color ?? c.text),
          c,
          onOpen: onOpen,
          recognizers: recognizers,
        ));
        i = end + 1;
        continue;
      }
    }
    // Inline image: ![alt](url)
    if (text.startsWith('![', i)) {
      final close = text.indexOf(']', i + 2);
      if (close >= i + 2 && close + 1 < text.length && text[close + 1] == '(') {
        final endParen = text.indexOf(')', close + 2);
        if (endParen > close) {
          final alt = text.substring(i + 2, close);
          final url = _cleanUrl(text.substring(close + 2, endParen));
          if (url.isNotEmpty) {
            flush();
            spans.add(WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                child: _MarkdownImage(alt: alt, url: url, maxWidth: 260, maxHeight: 180),
              ),
            ));
            i = endParen + 1;
            continue;
          }
        }
      }
    }
    // Markdown link: [label](url)
    if (ch == '[') {
      final close = text.indexOf(']', i + 1);
      if (close > i && close + 1 < text.length && text[close + 1] == '(') {
        final endParen = text.indexOf(')', close + 2);
        if (endParen > close) {
          final label = text.substring(i + 1, close);
          final url = _cleanUrl(text.substring(close + 2, endParen));
          if (url.isNotEmpty) {
            flush();
            spans.add(_linkSpan(label.isEmpty ? url : label, url, base, c, onOpen, recognizers));
            i = endParen + 1;
            continue;
          }
        }
      }
    }
    // Autolink: <https://...>
    if (ch == '<') {
      final close = text.indexOf('>', i + 1);
      if (close > i + 1) {
        final inner = text.substring(i + 1, close).trim();
        if (inner.startsWith('http://') || inner.startsWith('https://')) {
          flush();
          spans.add(_linkSpan(inner, inner, base, c, onOpen, recognizers));
          i = close + 1;
          continue;
        }
      }
    }
    // Bare URL
    if (text.startsWith('http://', i) || text.startsWith('https://', i)) {
      var end = i;
      while (end < text.length && !RegExp(r'\s').hasMatch(text[end])) {
        end++;
      }
      var url = text.substring(i, end);
      var trail = '';
      while (url.isNotEmpty && '.,);:!?'.contains(url[url.length - 1])) {
        trail = url[url.length - 1] + trail;
        url = url.substring(0, url.length - 1);
      }
      if (url.length > 8) {
        flush();
        spans.add(_linkSpan(url, url, base, c, onOpen, recognizers));
        buf.write(trail);
        i = end;
        continue;
      }
    }
    buf.write(ch);
    i++;
  }
  flush();
  return spans;
}

TextStyle _monoStyle(AppColors c, {double size = 12.8}) => TextStyle(
      color: c.text,
      fontSize: size,
      height: 1.5,
      fontFamily: 'monospace',
      fontFamilyFallback: kMonoFallback,
    );

// ---------------------------------------------------------------------------
// Lightweight regex-based syntax highlighting
// ---------------------------------------------------------------------------

const Set<String> _kHighlightKeywords = {
  'abstract', 'and', 'as', 'async', 'await', 'bool', 'break', 'case', 'catch', 'chan', 'char', 'class',
  'const', 'continue', 'def', 'default', 'defer', 'del', 'delete', 'do', 'double', 'elif', 'else', 'enum',
  'except', 'export', 'extends', 'extern', 'false', 'False', 'final', 'finally', 'float', 'fn', 'for', 'from',
  'func', 'function', 'go', 'if', 'impl', 'import', 'in', 'instanceof', 'int', 'interface', 'is', 'lambda',
  'let', 'long', 'map', 'match', 'mod', 'mut', 'namespace', 'new', 'nil', 'None', 'nonlocal', 'not', 'null',
  'NULL', 'object', 'operator', 'or', 'override', 'package', 'pass', 'private', 'protected', 'pub', 'public',
  'raise', 'range', 'return', 'select', 'self', 'short', 'signed', 'sizeof', 'static', 'struct', 'super',
  'switch', 'template', 'this', 'throw', 'trait', 'true', 'True', 'try', 'type', 'typedef', 'typename', 'typeof',
  'union', 'unsigned', 'use', 'using', 'val', 'var', 'virtual', 'void', 'volatile', 'when', 'where', 'while',
  'with', 'yield', 'sealed', 'suspend', 'inline', 'companion', 'data', 'fun', 'lateinit', 'delegate', 'event',
  'fixed', 'foreach', 'lock', 'out', 'ref', 'params', 'record', 'required',
};

final Map<String, RegExp> _highlightRegexCache = {};

const Set<String> _plainLangs = {'text', 'plaintext', 'txt', 'log', 'csv', 'markdown', 'md'};
const Set<String> _hashLangs = {
  'py', 'python', 'rb', 'ruby', 'sh', 'bash', 'zsh', 'shell', 'fish', 'yaml', 'yml', 'toml', 'dockerfile',
  'docker', 'makefile', 'make', 'r', 'perl', 'pl', 'powershell', 'ps1', 'ini', 'conf', 'cmake', 'elixir', 'ex',
  'nim', 'julia', 'jl', 'tcl', 'awk', 'nginx', 'crystal', 'cr', 'properties', 'env',
};
const Set<String> _htmlLangs = {'html', 'xml', 'svg', 'vue', 'xaml'};
const Set<String> _blockCommentLangs = {
  'c', 'cpp', 'c++', 'h', 'hpp', 'cc', 'cs', 'csharp', 'java', 'js', 'javascript', 'jsx', 'ts', 'typescript',
  'tsx', 'go', 'golang', 'rust', 'rs', 'swift', 'kotlin', 'kt', 'scala', 'dart', 'css', 'scss', 'less', 'php',
  'json', 'jsonc', 'proto', 'protobuf', 'solidity', 'sol', 'zig', 'objc', 'objective-c', 'groovy', 'gradle',
  'glsl', 'hlsl', 'sql', 'd', 'v', 'proto3',
};

String _normalizeLang(String language) {
  final trimmed = language.trim().toLowerCase();
  if (trimmed.isEmpty) return '';
  return trimmed.split(RegExp(r'[\s,;:{]')).first;
}

RegExp _highlightRegex(String lang) {
  return _highlightRegexCache.putIfAbsent(lang, () {
    if (_plainLangs.contains(lang)) return RegExp(r'(?!x)x');
    final parts = <String>[];
    parts.add(r'//[^\n]*');
    if (_hashLangs.contains(lang)) parts.add(r'#[^\n]*');
    if (_htmlLangs.contains(lang)) parts.add(r'<!--[\s\S]*?-->');
    if (const {'sql', 'lua'}.contains(lang)) parts.add(r'--[^\n]*');
    final supportsBlock = _blockCommentLangs.contains(lang) ||
        (!_hashLangs.contains(lang) && !_htmlLangs.contains(lang));
    if (supportsBlock) parts.add(r'/\*[\s\S]*?\*/');
    parts.add(r'"(?:\\.|[^"\\\n])*"');
    parts.add(r"'(?:\\.|[^'\\\n])*'");
    parts.add(r'`(?:\\.|[^`\\])*`');
    parts.add(r'\b(?:' + _kHighlightKeywords.join('|') + r')\b');
    parts.add(r'\b(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?)\b');
    return RegExp(parts.join('|'));
  });
}

bool _isCommentToken(String token) =>
    token.startsWith('//') ||
    token.startsWith('#') ||
    token.startsWith('/*') ||
    token.startsWith('<!--') ||
    token.startsWith('--');

final RegExp _numberTokenRe = RegExp(r'^(0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?)$');

List<InlineSpan> highlightCode(String code, String language, AppColors c, {TextStyle? baseStyle}) {
  final base = baseStyle ?? _monoStyle(c);
  final lang = _normalizeLang(language);
  final regex = _highlightRegex(lang);
  final spans = <InlineSpan>[];
  var last = 0;
  for (final match in regex.allMatches(code)) {
    if (match.start > last) {
      spans.add(TextSpan(text: code.substring(last, match.start), style: base));
    }
    final token = match.group(0)!;
    final TextStyle style;
    if (_isCommentToken(token)) {
      style = base.copyWith(color: c.faint, fontStyle: FontStyle.italic);
    } else if (token.startsWith('"') || token.startsWith("'") || token.startsWith('`')) {
      style = base.copyWith(color: c.success);
    } else if (_numberTokenRe.hasMatch(token)) {
      style = base.copyWith(color: c.warning);
    } else {
      style = base.copyWith(color: c.accent, fontWeight: FontWeight.w600);
    }
    spans.add(TextSpan(text: token, style: style));
    last = match.end;
  }
  if (last < code.length) {
    spans.add(TextSpan(text: code.substring(last), style: base));
  }
  if (spans.isEmpty) spans.add(TextSpan(text: code, style: base));
  return spans;
}

// ---------------------------------------------------------------------------
// Code block
// ---------------------------------------------------------------------------

class CodeBlock extends StatelessWidget {
  final String code;
  final String language;
  final double maxHeight;
  final void Function(String code, String language)? onOpenArtifact;

  const CodeBlock({
    super.key,
    required this.code,
    this.language = '',
    this.maxHeight = 460,
    this.onOpenArtifact,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final label = language.isEmpty ? 'code' : language;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: c.codeBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: c.codeHeader,
            padding: const EdgeInsets.only(left: 12, right: 4, top: 2, bottom: 2),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.muted, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 0.2),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${code.split('\n').length} lines',
                        style: TextStyle(color: c.faint, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                if (onOpenArtifact != null)
                  IconButton(
                    tooltip: 'Open in browser',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.open_in_browser_rounded, color: c.muted),
                    onPressed: () => onOpenArtifact!(code, language.isEmpty ? 'text' : language),
                  ),
                IconButton(
                  tooltip: 'Copy code',
                  iconSize: 15,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.content_copy_rounded, color: c.muted),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    showToast(context, 'Copied to clipboard');
                  },
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText.rich(
                  TextSpan(style: _monoStyle(c), children: highlightCode(code, language, c)),
                  maxLines: null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Markdown images
// ---------------------------------------------------------------------------

(Uint8List, String)? _decodeDataUrl(String url) {
  final match = RegExp(r'^data:([^;,]+)?(;base64)?,(.*)$', dotAll: true).firstMatch(url);
  if (match == null || match.group(2) == null) return null;
  try {
    return (base64Decode(match.group(3) ?? ''), match.group(1) ?? 'image/png');
  } catch (_) {
    return null;
  }
}

class _MarkdownImage extends StatelessWidget {
  final String alt;
  final String url;
  final double maxWidth;
  final double maxHeight;

  const _MarkdownImage({
    required this.alt,
    required this.url,
    required this.maxWidth,
    required this.maxHeight,
  });

  Widget _fallback(AppColors c) {
    final trimmedAlt = alt.trim();
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, size: 18, color: c.muted),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (trimmedAlt.isNotEmpty)
                  Text(trimmedAlt, style: TextStyle(fontSize: 12.5, color: c.text, fontWeight: FontWeight.w600)),
                Text(
                  url,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: c.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    Widget errorBuilder(BuildContext ctx, Object error, StackTrace? stackTrace) => _fallback(c);
    final Widget image;
    final data = _decodeDataUrl(url);
    if (data != null) {
      image = Image.memory(
        data.$1,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: errorBuilder,
      );
    } else {
      image = Image.network(
        url,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: errorBuilder,
        loadingBuilder: (ctx, child, progress) {
          if (progress == null) return child;
          return Container(
            width: 140,
            height: 88,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent)),
          );
        },
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
      child: ClipRRect(borderRadius: BorderRadius.circular(8), child: image),
    );
  }
}

class MarkdownView extends StatefulWidget {
  final String text;
  final bool compact;
  final void Function(String code, String language)? onOpenArtifact;

  const MarkdownView(this.text, {super.key, this.compact = false, this.onOpenArtifact});

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds happen frequently while streaming; drop recognizers from the
    // previous span tree before creating the new one.
    _disposeRecognizers();
    final c = AppColors.of(context);
    final base = TextStyle(color: c.text, fontSize: widget.compact ? 13.5 : 14.8, height: 1.6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _buildBlocks(context, widget.text, base, c),
    );
  }

  bool _isTableSep(String line) => RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$').hasMatch(line);

  List<String> _tableCells(String line) {
    var t = line.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((s) => s.trim()).toList();
  }

  bool _isStandaloneImage(String trimmed) => RegExp(r'^!\[[^\]]*\]\(.+\)$').hasMatch(trimmed);

  bool _startsBlock(String line, int index, List<String> lines) {
    final t = line.trim();
    if (t.startsWith('```')) return true;
    if (t.startsWith('~~~')) return true;
    if (RegExp(r'^#{1,6}\s+').hasMatch(t)) return true;
    if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) return true;
    if (t.startsWith('>')) return true;
    if (RegExp(r'^\s*([-*+]|\d+[.)])\s+').hasMatch(line)) return true;
    if (_isStandaloneImage(t)) return true;
    if (t.contains('|') && index + 1 < lines.length && _isTableSep(lines[index + 1])) return true;
    return false;
  }

  List<Widget> _buildBlocks(BuildContext context, String source, TextStyle base, AppColors c) {
    final blocks = <Widget>[];
    final lines = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    var i = 0;
    void onOpen(String url) => openExternalUrl(context, url);

    List<InlineSpan> inline(String s, TextStyle style) => _inlineSpans(
          s,
          style,
          c,
          onOpen: onOpen,
          recognizers: _recognizers,
        );

    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      // Fenced code
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        final fence = trimmed.substring(0, 3);
        final lang = trimmed.substring(3).trim();
        final code = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith(fence)) {
          code.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(CodeBlock(
          code: code.join('\n'),
          language: lang,
          onOpenArtifact: widget.onOpenArtifact,
        ));
        continue;
      }

      // Standalone image
      if (_isStandaloneImage(trimmed)) {
        final imgMatch = RegExp(r'^!\[([^\]]*)\]\((.+)\)$').firstMatch(trimmed);
        if (imgMatch != null) {
          final alt = imgMatch.group(1) ?? '';
          final url = _cleanUrl(imgMatch.group(2) ?? '');
          if (url.isNotEmpty) {
            blocks.add(Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _MarkdownImage(alt: alt, url: url, maxWidth: 520, maxHeight: 380),
              ),
            ));
            i++;
            continue;
          }
        }
      }

      // Heading
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
      if (heading != null) {
        final level = heading.group(1)!.length;
        final content = heading.group(2)!.replaceAll(RegExp(r'\s+#+\s*$'), '');
        final size = switch (level) { 1 => 24.0, 2 => 20.5, 3 => 17.5, 4 => 15.8, _ => 14.8 };
        final style = base.copyWith(fontSize: widget.compact ? size * 0.9 : size, fontWeight: FontWeight.w700, height: 1.3);
        blocks.add(Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 10 : 6, bottom: 6),
          child: Text.rich(TextSpan(style: style, children: inline(content, style))),
        ));
        i++;
        continue;
      }

      // Horizontal rule
      if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(trimmed)) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(color: c.border, height: 1),
        ));
        i++;
        continue;
      }

      // Table
      if (trimmed.contains('|') && i + 1 < lines.length && _isTableSep(lines[i + 1])) {
        final header = _tableCells(trimmed);
        i += 2;
        final rows = <List<String>>[];
        while (i < lines.length && lines[i].trim().contains('|') && lines[i].trim().isNotEmpty) {
          rows.add(_tableCells(lines[i]));
          i++;
        }
        blocks.add(_buildTable(context, header, rows, base, c, inline));
        continue;
      }

      // Blockquote
      if (trimmed.startsWith('>')) {
        final inner = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          var l = lines[i].trim().substring(1);
          if (l.startsWith(' ')) l = l.substring(1);
          inner.add(l);
          i++;
        }
        blocks.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: c.border, width: 3))),
          child: MarkdownView(inner.join('\n'), compact: true, onOpenArtifact: widget.onOpenArtifact),
        ));
        continue;
      }

      // Lists (including task lists)
      final listMatch = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(line);
      if (listMatch != null) {
        final items = <Widget>[];
        while (i < lines.length) {
          final m = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(lines[i]);
          if (m == null) {
            // Allow lazy continuation lines for list items.
            if (lines[i].trim().isNotEmpty && !_startsBlock(lines[i], i, lines) && items.isNotEmpty && !lines[i].startsWith('  ')) {
              break;
            }
            if (lines[i].trim().isNotEmpty && !_startsBlock(lines[i], i, lines)) {
              i++;
              continue;
            }
            break;
          }
          final indent = m.group(1)!.length;
          final marker = m.group(2)!;
          final content = m.group(3)!;
          final isOrdered = RegExp(r'^\d').hasMatch(marker);
          final taskMatch = !isOrdered ? RegExp(r'^\[([ xX])\]\s+(.*)$').firstMatch(content) : null;
          final taskChecked = taskMatch != null && taskMatch.group(1)!.toLowerCase() == 'x';
          final itemContent = taskMatch != null ? taskMatch.group(2)! : content;
          final bullet = isOrdered ? marker.replaceAll(')', '.').trim() : (indent >= 2 ? '◦' : '•');
          items.add(Padding(
            padding: EdgeInsets.only(left: 4.0 + (indent ~/ 2) * 14.0, bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: isOrdered ? 26 : 18,
                  child: taskMatch != null
                      ? Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            taskChecked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            size: 15,
                            color: taskChecked ? c.accent : c.muted,
                          ),
                        )
                      : Text(
                          bullet,
                          style: base.copyWith(color: c.muted, fontWeight: FontWeight.w600),
                        ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(style: base, children: inline(itemContent, base))),
                ),
              ],
            ),
          ));
          i++;
        }
        blocks.add(Padding(padding: const EdgeInsets.only(top: 2, bottom: 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: items)));
        continue;
      }

      // Paragraph
      final para = <String>[trimmed];
      i++;
      while (i < lines.length && lines[i].trim().isNotEmpty && !_startsBlock(lines[i], i, lines)) {
        para.add(lines[i].trim());
        i++;
      }
      final text = para.join(' ');
      blocks.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text.rich(TextSpan(style: base, children: inline(text, base))),
      ));
    }

    return blocks;
  }

  Widget _buildTable(
    BuildContext context,
    List<String> header,
    List<List<String>> rows,
    TextStyle base,
    AppColors c,
    List<InlineSpan> Function(String text, TextStyle style) inline,
  ) {
    TableRow buildRow(List<String> cells, {bool isHeader = false}) {
      return TableRow(
        decoration: BoxDecoration(color: isHeader ? c.card : null),
        children: List.generate(header.length, (idx) {
          final value = idx < cells.length ? cells[idx] : '';
          final style = base.copyWith(fontWeight: isHeader ? FontWeight.w700 : FontWeight.w400, fontSize: 13.5, height: 1.4);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text.rich(TextSpan(style: style, children: inline(value, style))),
          );
        }),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border.all(color: c.border), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(horizontalInside: BorderSide(color: c.border, width: 0.7)),
          children: [buildRow(header, isHeader: true), ...rows.map((r) => buildRow(r))],
        ),
      ),
    );
  }
}
