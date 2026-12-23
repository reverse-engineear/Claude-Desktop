import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../theme.dart';

const List<String> kMonoFallback = ['DejaVu Sans Mono', 'Menlo', 'Consolas', 'Courier New', 'monospace'];

bool _isWordChar(String ch) => RegExp(r'[A-Za-z0-9]').hasMatch(ch);

List<InlineSpan> _inlineSpans(String text, TextStyle base, AppColors c) {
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
    if (ch == '\\' && i + 1 < text.length && r'\`*_{}[]()#+-.!~'.contains(text[i + 1])) {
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
        spans.addAll(_inlineSpans(text.substring(i + 2, end), base.copyWith(fontWeight: FontWeight.w700, color: c.text), c));
        i = end + 2;
        continue;
      }
    }
    if (text.startsWith('~~', i)) {
      final end = text.indexOf('~~', i + 2);
      if (end > i + 1) {
        flush();
        spans.addAll(_inlineSpans(text.substring(i + 2, end), base.copyWith(decoration: TextDecoration.lineThrough), c));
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
        spans.addAll(_inlineSpans(text.substring(i + 1, end), base.copyWith(fontStyle: FontStyle.italic, color: base.color ?? c.text), c));
        i = end + 1;
        continue;
      }
    }
    if (ch == '[') {
      final close = text.indexOf(']', i + 1);
      if (close > i && close + 1 < text.length && text[close + 1] == '(') {
        final endParen = text.indexOf(')', close + 2);
        if (endParen > close) {
          flush();
          final label = text.substring(i + 1, close);
          spans.add(TextSpan(
            text: label,
            style: base.copyWith(color: c.accent, decoration: TextDecoration.underline, decorationColor: c.accent.withValues(alpha: 0.5)),
          ));
          i = endParen + 1;
          continue;
        }
      }
    }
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
        spans.add(TextSpan(text: url, style: base.copyWith(color: c.accent)));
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

class CodeBlock extends StatelessWidget {
  final String code;
  final String language;
  final double maxHeight;

  const CodeBlock({super.key, required this.code, this.language = '', this.maxHeight = 460});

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
                  child: Text(
                    label,
                    style: TextStyle(color: c.muted, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 0.2),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy code',
                  iconSize: 15,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.content_copy_rounded, color: c.muted),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied to clipboard'), duration: Duration(seconds: 1)));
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
                child: SelectableText(code, style: _monoStyle(c), maxLines: null),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MarkdownView extends StatelessWidget {
  final String text;
  final bool compact;

  const MarkdownView(this.text, {super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final base = TextStyle(color: c.text, fontSize: compact ? 13.5 : 14.8, height: 1.6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _buildBlocks(context, text, base, c),
    );
  }

  bool _isTableSep(String line) => RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$').hasMatch(line);

  List<String> _tableCells(String line) {
    var t = line.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((s) => s.trim()).toList();
  }

  bool _startsBlock(String line, int index, List<String> lines) {
    final t = line.trim();
    if (t.startsWith('```')) return true;
    if (RegExp(r'^#{1,6}\s+').hasMatch(t)) return true;
    if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) return true;
    if (t.startsWith('>')) return true;
    if (RegExp(r'^\s*([-*+]|\d+[.)])\s+').hasMatch(line)) return true;
    if (t.contains('|') && index + 1 < lines.length && _isTableSep(lines[index + 1])) return true;
    return false;
  }

  List<Widget> _buildBlocks(BuildContext context, String source, TextStyle base, AppColors c) {
    final blocks = <Widget>[];
    final lines = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    var i = 0;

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
        blocks.add(CodeBlock(code: code.join('\n'), language: lang));
        continue;
      }

      // Heading
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
      if (heading != null) {
        final level = heading.group(1)!.length;
        final content = heading.group(2)!.replaceAll(RegExp(r'\s+#+\s*$'), '');
        final size = switch (level) { 1 => 24.0, 2 => 20.5, 3 => 17.5, 4 => 15.8, _ => 14.8 };
        final style = base.copyWith(fontSize: compact ? size * 0.9 : size, fontWeight: FontWeight.w700, height: 1.3);
        blocks.add(Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 10 : 6, bottom: 6),
          child: Text.rich(TextSpan(style: style, children: _inlineSpans(content, style, c))),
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
        blocks.add(_buildTable(context, header, rows, base, c));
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
          child: MarkdownView(inner.join('\n'), compact: true),
        ));
        continue;
      }

      // Lists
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
          final bullet = isOrdered ? marker.replaceAll(')', '.').trim() : (indent >= 2 ? '◦' : '•');
          items.add(Padding(
            padding: EdgeInsets.only(left: 4.0 + (indent ~/ 2) * 14.0, bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: isOrdered ? 26 : 18,
                  child: Text(
                    bullet,
                    style: base.copyWith(color: c.muted, fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(style: base, children: _inlineSpans(content, base, c))),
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
        child: Text.rich(TextSpan(style: base, children: _inlineSpans(text, base, c))),
      ));
    }

    return blocks;
  }

  Widget _buildTable(BuildContext context, List<String> header, List<List<String>> rows, TextStyle base, AppColors c) {
    TableRow buildRow(List<String> cells, {bool isHeader = false}) {
      return TableRow(
        decoration: BoxDecoration(color: isHeader ? c.card : null),
        children: List.generate(header.length, (idx) {
          final value = idx < cells.length ? cells[idx] : '';
          final style = base.copyWith(fontWeight: isHeader ? FontWeight.w700 : FontWeight.w400, fontSize: 13.5, height: 1.4);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text.rich(TextSpan(style: style, children: _inlineSpans(value, style, c))),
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
