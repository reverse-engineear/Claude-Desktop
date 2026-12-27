import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import 'markdown_view.dart' show kMonoFallback;

/// Returns the zero-based indices of lines in [code] that contain [query]
/// (case-insensitive). An empty query returns an empty list.
List<int> artifactMatchingLines(String code, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const <int>[];
  final lines = code.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final result = <int>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].toLowerCase().contains(q)) result.add(i);
  }
  return result;
}

/// Counts case-insensitive occurrences of [query] in [code].
int artifactMatchCount(String code, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return 0;
  final lower = code.toLowerCase();
  var count = 0;
  var start = 0;
  while (true) {
    final idx = lower.indexOf(q, start);
    if (idx < 0) break;
    count++;
    start = idx + q.length;
  }
  return count;
}

enum _TokenKind { plain, comment, string, number, keyword, tag }

class _Token {
  final int start;
  final int end;
  final _TokenKind kind;

  const _Token(this.start, this.end, this.kind);
}

class _LineHighlighter {
  final RegExp? pattern;
  final List<_TokenKind> groupKinds;

  const _LineHighlighter(this.pattern, this.groupKinds);

  List<_Token> tokenize(String line) {
    final p = pattern;
    if (p == null || line.isEmpty) {
      return <_Token>[_Token(0, line.length, _TokenKind.plain)];
    }
    final tokens = <_Token>[];
    var cursor = 0;
    for (final m in p.allMatches(line)) {
      if (m.start > cursor) tokens.add(_Token(cursor, m.start, _TokenKind.plain));
      var kind = _TokenKind.plain;
      for (var g = 1; g <= groupKinds.length; g++) {
        if (m.group(g) != null) {
          kind = groupKinds[g - 1];
          break;
        }
      }
      if (m.end > m.start) tokens.add(_Token(m.start, m.end, kind));
      cursor = m.end;
    }
    if (cursor < line.length) tokens.add(_Token(cursor, line.length, _TokenKind.plain));
    return tokens;
  }
}

const List<String> _baseKeywords = [
  'if', 'else', 'for', 'while', 'do', 'switch', 'case', 'default', 'break', 'continue',
  'return', 'function', 'class', 'interface', 'enum', 'struct', 'extends', 'implements',
  'const', 'final', 'let', 'var', 'static', 'void', 'int', 'double', 'bool', 'String',
  'import', 'export', 'from', 'package', 'in', 'of', 'new', 'this', 'super', 'true',
  'false', 'null', 'undefined', 'try', 'catch', 'finally', 'throw', 'throws', 'async',
  'await', 'yield', 'public', 'private', 'protected', 'abstract', 'override', 'def',
  'elif', 'lambda', 'pass', 'with', 'as', 'and', 'or', 'not', 'is', 'None', 'True',
  'False', 'fn', 'pub', 'mut', 'impl', 'trait', 'use', 'mod', 'match', 'type', 'where',
  'self', 'go', 'defer', 'chan', 'select', 'range', 'map', 'nil', 'echo', 'fi', 'then',
  'done', 'extends', 'instanceof', 'typeof', 'delete', 'keyof', 'readonly', 'namespace',
];

const Map<String, List<String>> _extraKeywords = {
  'c': [
    'required', 'late', 'factory', 'typedef', 'extension', 'mixin', 'sealed', 'when',
    'get', 'set', 'show', 'hide', 'on', 'dynamic', 'num', 'List', 'Map', 'Set', 'Future',
    'Stream', 'Widget', 'BuildContext', 'State', 'StatefulWidget', 'StatelessWidget',
    'boolean', 'number', 'any', 'unknown', 'never', 'declare', 'override', 'crate',
    'unsafe', 'extern', 'loop', 'async', 'await', 'try', 'catch', 'finally',
  ],
  'hash': [
    'def', 'elif', 'lambda', 'pass', 'yield', 'global', 'nonlocal', 'assert', 'raise',
    'except', 'finally', 'with', 'as', 'None', 'True', 'False', 'self', 'print',
    'echo', 'fi', 'then', 'do', 'done', 'esac', 'local', 'export', 'source', 'alias',
    'unset', 'readonly', 'declare', 'begin', 'end', 'rescue', 'ensure', 'require',
  ],
  'sql': [
    'SELECT', 'FROM', 'WHERE', 'JOIN', 'LEFT', 'RIGHT', 'INNER', 'OUTER', 'ON', 'GROUP',
    'BY', 'ORDER', 'LIMIT', 'OFFSET', 'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET',
    'DELETE', 'CREATE', 'TABLE', 'ALTER', 'DROP', 'INDEX', 'VIEW', 'AS', 'AND', 'OR',
    'NOT', 'NULL', 'IS', 'IN', 'LIKE', 'ILIKE', 'DISTINCT', 'HAVING', 'UNION', 'ALL',
    'CASE', 'WHEN', 'THEN', 'ELSE', 'END', 'COUNT', 'SUM', 'AVG', 'MIN', 'MAX',
    'PRIMARY', 'KEY', 'FOREIGN', 'REFERENCES', 'DEFAULT', 'UNIQUE', 'BETWEEN', 'EXISTS',
    'ASC', 'DESC', 'RETURNING', 'WITH',
  ],
};

class _Highlighters {
  static final Map<String, _LineHighlighter> _cache = {};

  static _LineHighlighter forLanguage(String language) {
    final family = _family(language);
    return _cache.putIfAbsent(family, () => _build(family));
  }

  static String _family(String language) {
    final l = language.toLowerCase();
    if (l == 'html' || l == 'htm' || l == 'xml' || l == 'svg' || l == 'xhtml' || l == 'vue') return 'markup';
    if (l == 'css' || l == 'scss' || l == 'less') return 'css';
    if (l == 'python' || l == 'py' || l == 'bash' || l == 'sh' || l == 'shell' || l == 'zsh' || l == 'yaml' || l == 'yml' || l == 'toml' || l == 'ini' || l == 'ruby' || l == 'rb') {
      return 'hash';
    }
    if (l == 'sql') return 'sql';
    if (l == 'markdown' || l == 'md' || l == 'txt' || l == 'text' || l == 'plain') return 'plain';
    return 'c';
  }

  static String _keywordPattern(String family) {
    final words = <String>{
      ..._baseKeywords,
      ...?_extraKeywords[family],
    };
    final sorted = words.toList()..sort((a, b) => b.length.compareTo(a.length));
    return sorted.map(RegExp.escape).join('|');
  }

  static const String _stringPart =
      r'''(?:'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|`(?:\\.|[^`\\])*`)''';
  static const String _numberPart = r'\b(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?)\b';

  static _LineHighlighter _build(String family) {
    switch (family) {
      case 'plain':
        return const _LineHighlighter(null, []);
      case 'markup':
        return _LineHighlighter(
          RegExp('(<!--.*?-->)|(<[^>]*>)|($_stringPart)'),
          const [_TokenKind.comment, _TokenKind.tag, _TokenKind.string],
        );
      case 'css':
        return _LineHighlighter(
          RegExp('(/\\*.*?\\*/)|($_stringPart)|($_numberPart)'),
          const [_TokenKind.comment, _TokenKind.string, _TokenKind.number],
        );
      case 'hash':
        final kw = _keywordPattern(family);
        return _LineHighlighter(
          RegExp('(#.*)|($_stringPart)|($_numberPart)|(\\b(?:$kw)\\b)'),
          const [_TokenKind.comment, _TokenKind.string, _TokenKind.number, _TokenKind.keyword],
        );
      case 'sql':
        final kw = _keywordPattern(family);
        return _LineHighlighter(
          RegExp('(--.*|/\\*.*?\\*/)|($_stringPart)|($_numberPart)|(\\b(?:$kw)\\b)', caseSensitive: false),
          const [_TokenKind.comment, _TokenKind.string, _TokenKind.number, _TokenKind.keyword],
        );
      default:
        final kw = _keywordPattern(family);
        return _LineHighlighter(
          RegExp('(//.*|/\\*.*?\\*/)|($_stringPart)|($_numberPart)|(\\b(?:$kw)\\b)'),
          const [_TokenKind.comment, _TokenKind.string, _TokenKind.number, _TokenKind.keyword],
        );
    }
  }
}

TextStyle _monoBase(AppColors c) => TextStyle(
      color: c.text,
      fontSize: 12.8,
      height: 1.55,
      fontFamily: 'monospace',
      fontFamilyFallback: kMonoFallback,
    );

TextStyle _tokenStyle(_TokenKind kind, AppColors c, TextStyle base) {
  switch (kind) {
    case _TokenKind.comment:
      return base.copyWith(color: c.muted, fontStyle: FontStyle.italic);
    case _TokenKind.string:
      return base.copyWith(color: c.success);
    case _TokenKind.number:
      return base.copyWith(color: c.warning);
    case _TokenKind.keyword:
      return base.copyWith(color: c.accent, fontWeight: FontWeight.w600);
    case _TokenKind.tag:
      return base.copyWith(color: c.accent);
    case _TokenKind.plain:
      return base;
  }
}

List<InlineSpan> _spansForLine({
  required String line,
  required _LineHighlighter highlighter,
  required AppColors c,
  required String query,
  required bool activeLine,
}) {
  final base = _monoBase(c);
  final tokens = highlighter.tokenize(line);
  final q = query.trim().toLowerCase();
  final ranges = <List<int>>[];
  if (q.isNotEmpty) {
    final lower = line.toLowerCase();
    var start = 0;
    while (true) {
      final idx = lower.indexOf(q, start);
      if (idx < 0) break;
      ranges.add([idx, idx + q.length]);
      start = idx + q.length;
    }
  }
  if (ranges.isEmpty) {
    return tokens
        .where((t) => t.end > t.start)
        .map((t) => TextSpan(text: line.substring(t.start, t.end), style: _tokenStyle(t.kind, c, base)))
        .toList();
  }

  final boundaries = <int>{0, line.length};
  for (final t in tokens) {
    boundaries.add(t.start);
    boundaries.add(t.end);
  }
  for (final r in ranges) {
    boundaries.add(r[0]);
    boundaries.add(r[1]);
  }
  final sorted = boundaries.toList()..sort();
  final matchBg = activeLine
      ? c.accent.withValues(alpha: c.isDark ? 0.42 : 0.30)
      : c.warning.withValues(alpha: c.isDark ? 0.35 : 0.30);
  final spans = <InlineSpan>[];
  var ti = 0;
  for (var i = 0; i < sorted.length - 1; i++) {
    final a = sorted[i];
    final b = sorted[i + 1];
    if (b <= a) continue;
    while (ti < tokens.length && tokens[ti].end <= a) {
      ti++;
    }
    final token = (ti < tokens.length && tokens[ti].start <= a) ? tokens[ti] : null;
    var style = _tokenStyle(token?.kind ?? _TokenKind.plain, c, base);
    final inMatch = ranges.any((r) => r[0] <= a && b <= r[1]);
    if (inMatch) {
      style = style.copyWith(
        backgroundColor: matchBg,
        color: c.isDark ? Colors.white : c.text,
        fontWeight: FontWeight.w700,
      );
    }
    spans.add(TextSpan(text: line.substring(a, b), style: style));
  }
  return spans;
}

class ArtifactCodeView extends StatelessWidget {
  final String code;
  final String language;
  final bool wrap;
  final String findQuery;
  final bool filterOnlyMatches;
  final int? activeMatchLine;
  final ScrollController controller;
  final EdgeInsets padding;

  const ArtifactCodeView({
    super.key,
    required this.code,
    required this.language,
    required this.wrap,
    required this.findQuery,
    required this.filterOnlyMatches,
    required this.activeMatchLine,
    required this.controller,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 16),
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final normalized = code.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final allLines = normalized.split('\n');
    final query = findQuery.trim();
    final qLower = query.toLowerCase();

    final entries = <MapEntry<int, String>>[];
    for (var i = 0; i < allLines.length; i++) {
      final line = allLines[i];
      if (filterOnlyMatches && qLower.isNotEmpty && !line.toLowerCase().contains(qLower)) continue;
      entries.add(MapEntry(i, line));
    }
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            filterOnlyMatches && query.isNotEmpty ? 'No lines match "$query".' : 'Nothing to preview.',
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
        ),
      );
    }

    var longest = '';
    for (final e in entries) {
      if (e.value.length > longest.length) longest = e.value;
    }

    final base = _monoBase(c);
    final gutterDigits = '${allLines.length}'.length;
    final gutterWidth = gutterDigits * 8.0 + 18;
    final highlighter = _Highlighters.forLanguage(language);

    final tp = TextPainter(
      text: TextSpan(text: longest.isEmpty ? ' ' : longest, style: base),
      maxLines: 1,
      textDirection: Directionality.of(context),
    )..layout();
    final measuredWidth = tp.width;
    tp.dispose();

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : 640.0;
        final viewportHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : 420.0;
        final contentWidth = wrap
            ? viewportWidth
            : math.max(viewportWidth, gutterWidth + measuredWidth + padding.horizontal + 8);

        final list = SizedBox(
          width: contentWidth,
          height: viewportHeight,
          child: Scrollbar(
            controller: controller,
            child: ListView.builder(
              controller: controller,
              padding: padding,
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                final lineNo = entry.key;
                final line = entry.value;
                final isMatch = qLower.isNotEmpty && line.toLowerCase().contains(qLower);
                final isActive = activeMatchLine != null && activeMatchLine == lineNo;
                final spans = _spansForLine(
                  line: line,
                  highlighter: highlighter,
                  c: c,
                  query: query,
                  activeLine: isActive,
                );
                final background = isActive
                    ? c.accent.withValues(alpha: c.isDark ? 0.16 : 0.10)
                    : isMatch
                        ? c.warning.withValues(alpha: c.isDark ? 0.10 : 0.08)
                        : null;
                final lineNoStyle = TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: kMonoFallback,
                  fontSize: 11.5,
                  height: 1.55,
                  color: isActive || isMatch ? c.muted : c.faint,
                );
                final text = Text.rich(
                  TextSpan(style: base, children: spans),
                  softWrap: wrap,
                  overflow: TextOverflow.visible,
                );
                return Container(
                  color: background,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: gutterWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text('${lineNo + 1}', textAlign: TextAlign.right, style: lineNoStyle),
                        ),
                      ),
                      if (wrap) Expanded(child: text) else text,
                    ],
                  ),
                );
              },
            ),
          ),
        );

        final body = wrap
            ? list
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: list,
              );
        return SelectionArea(child: body);
      },
    );
  }
}
