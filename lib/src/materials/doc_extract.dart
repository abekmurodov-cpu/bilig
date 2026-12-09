import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/note_format.dart';

/// One piece of a document as read into text.
enum DocBlockKind { heading, paragraph, bullet, row }

class DocBlock {
  const DocBlock(this.kind, this.text, {this.level = 0, this.cells = const []});

  const DocBlock.row(this.cells)
      : kind = DocBlockKind.row,
        text = '',
        level = 0;

  final DocBlockKind kind;
  final String text;

  /// Heading level (1–3) or list depth.
  final int level;

  /// A table row's cells.
  final List<String> cells;

  /// What the block says, a row's cells joined.
  String get plain => kind == DocBlockKind.row ? cells.where((c) => c.isNotEmpty).join(' | ') : text;
}

/// A page of a document: a slide, a sheet, or a section of a long text.
class DocPage {
  const DocPage(this.title, this.blocks);

  final String? title;
  final List<DocBlock> blocks;

  String get text => [?title, for (final b in blocks) b.plain].join('\n');
}

class DocContent {
  const DocContent(this.pages);

  final List<DocPage> pages;

  bool get isEmpty => pages.every((p) => p.blocks.isEmpty);
}

class DocReadException implements Exception {
  const DocReadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Characters after which a long text starts a new reading section.
const int sectionChars = 3000;

/// Most rows and columns read from one spreadsheet sheet.
const int maxSheetRows = 1000;
const int maxSheetCols = 40;

/// Reads a Word, PowerPoint, Excel, OpenDocument, text, Markdown or CSV file
/// ([extension] without the dot) into pages of text.
DocContent extractDocument(Uint8List bytes, String extension) {
  switch (extension) {
    case 'txt':
      return _sections(_textBlocks(_decode(bytes), markdown: false));
    case 'md' || 'markdown':
      return _sections(_textBlocks(_decode(bytes), markdown: true));
    case 'csv':
      return _table(_decode(bytes), ',');
    case 'tsv':
      return _table(_decode(bytes), '\t');
  }
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const DocReadException('The file is damaged or not what its name says.');
  }
  XmlDocument part(String name) {
    final file = zip.findFile(name);
    if (file == null) throw DocReadException('Missing $name.');
    return XmlDocument.parse(utf8.decode(file.content as List<int>, allowMalformed: true));
  }

  XmlDocument? maybe(String name) => zip.findFile(name) == null ? null : part(name);
  try {
    return switch (extension) {
      'docx' => _docx(part('word/document.xml')),
      'pptx' => _pptx(zip, part),
      'xlsx' => _xlsx(part('xl/workbook.xml'), maybe('xl/_rels/workbook.xml.rels'),
          maybe('xl/sharedStrings.xml'), part),
      'odt' => _odt(part('content.xml')),
      'odp' => _odp(part('content.xml')),
      'ods' => _ods(part('content.xml')),
      _ => throw DocReadException('Bilig can’t read .$extension files.'),
    };
  } on DocReadException {
    rethrow;
  } on XmlException {
    throw const DocReadException('The file is damaged.');
  }
}

String _decode(Uint8List bytes) {
  var b = bytes;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) b = b.sublist(3);
  return utf8.decode(b, allowMalformed: true).replaceAll('\r\n', '\n');
}

// --- Plain text and Markdown ----------------------------------------------

List<DocBlock> _textBlocks(String text, {required bool markdown}) {
  final out = <DocBlock>[];
  if (!markdown) {
    for (final para in text.split(RegExp(r'\n\s*\n'))) {
      final t = para.trim();
      if (t.isNotEmpty) out.add(DocBlock(DocBlockKind.paragraph, t));
    }
    return out;
  }
  for (final block in parseNote(text)) {
    String words(List<Inline> runs) => runs.map((r) => r.text).join().trim();
    final b = switch (block) {
      HeadingBlock(:final level, :final inlines) =>
        DocBlock(DocBlockKind.heading, words(inlines), level: level.clamp(1, 3)),
      ListItemBlock(:final inlines, :final depth) =>
        DocBlock(DocBlockKind.bullet, words(inlines), level: depth),
      ParagraphBlock(:final inlines) || QuoteBlock(:final inlines) =>
        DocBlock(DocBlockKind.paragraph, words(inlines)),
      CodeBlock(:final code) => DocBlock(DocBlockKind.paragraph, code),
      MathBlock(:final tex) => DocBlock(DocBlockKind.paragraph, tex),
      DividerBlock() => null,
    };
    if (b != null && b.plain.isNotEmpty) out.add(b);
  }
  return out;
}

/// Splits a long flow of blocks into reading sections: at a top heading once
/// the section has some text, or when it grows past [sectionChars].
DocContent _sections(List<DocBlock> blocks, {List<int> breaks = const []}) {
  final pages = <DocPage>[];
  var current = <DocBlock>[];
  var chars = 0;
  void flush() {
    if (current.isEmpty) return;
    pages.add(DocPage(null, current));
    current = [];
    chars = 0;
  }

  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    final topHeading = b.kind == DocBlockKind.heading && b.level <= 1 && chars > sectionChars ~/ 4;
    if (breaks.contains(i) || topHeading || chars > sectionChars) flush();
    current.add(b);
    chars += b.plain.length;
  }
  flush();
  return DocContent(pages.isEmpty ? const [DocPage(null, [])] : pages);
}

DocContent _table(String text, String sep) {
  final rows = <DocBlock>[];
  for (final cells in parseDelimited(text, sep)) {
    if (rows.length >= maxSheetRows) break;
    if (cells.every((c) => c.trim().isEmpty)) continue;
    rows.add(DocBlock.row([for (final c in cells.take(maxSheetCols)) c.trim()]));
  }
  return DocContent([DocPage(null, rows)]);
}

/// Rows of a CSV/TSV text, honouring quoted cells ("a, b" and "" for ").
List<List<String>> parseDelimited(String text, String sep) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n') {
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

// --- XML helpers ------------------------------------------------------------

Iterable<XmlElement> _kids(XmlElement e, [String? local]) =>
    e.childElements.where((c) => local == null || c.name.local == local);

XmlElement? _kid(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

Iterable<XmlElement> _all(XmlNode e, String local) =>
    e.descendants.whereType<XmlElement>().where((c) => c.name.local == local);

String? _attr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

/// A relationship id (`r:id`), not a plain `id` on the same element.
String? _relId(XmlElement e) {
  for (final a in e.attributes) {
    if (a.name.local == 'id' && a.name.prefix != null) return a.value;
  }
  return null;
}

String _squash(String s) => s.replaceAll(RegExp(r'[ \t ]+'), ' ').trim();

// --- Word (.docx) -----------------------------------------------------------

DocContent _docx(XmlDocument doc) {
  final body = _all(doc, 'body').firstOrNull;
  if (body == null) return const DocContent([]);
  final blocks = <DocBlock>[];
  final breaks = <int>[];
  for (final el in body.childElements) {
    if (el.name.local == 'p') {
      if (_all(el, 'br').any((b) => _attr(b, 'type') == 'page') ||
          _all(el, 'lastRenderedPageBreak').isNotEmpty) {
        breaks.add(blocks.length);
      }
      final block = _wordParagraph(el);
      if (block != null) blocks.add(block);
    } else if (el.name.local == 'tbl') {
      for (final tr in _all(el, 'tr')) {
        final cells = [
          for (final tc in _kids(tr, 'tc'))
            _squash(_kids(tc, 'p').map(_wordText).join(' ')),
        ];
        if (cells.any((c) => c.isNotEmpty)) blocks.add(DocBlock.row(cells));
      }
    } else if (el.name.local == 'sdt') {
      for (final p in _all(el, 'p')) {
        final block = _wordParagraph(p);
        if (block != null) blocks.add(block);
      }
    }
  }
  return _sections(blocks, breaks: breaks);
}

String _wordText(XmlElement p) {
  final out = StringBuffer();
  for (final node in p.descendants.whereType<XmlElement>()) {
    switch (node.name.local) {
      case 't':
        out.write(node.innerText);
      case 'tab':
        if (node.parentElement?.name.local == 'r') out.write('\t');
      case 'br' || 'cr':
        out.write('\n');
    }
  }
  return out.toString();
}

DocBlock? _wordParagraph(XmlElement p) {
  final text = _wordText(p).replaceAll(RegExp(r'[  ]+'), ' ').trim();
  if (text.isEmpty) return null;
  final pPr = _kid(p, 'pPr');
  final style = pPr == null ? null : _attr(_kid(pPr, 'pStyle') ?? pPr, 'val');
  final outline = pPr == null ? null : _kid(pPr, 'outlineLvl');
  final heading = RegExp(r'^(?:heading|заголовок|berschrift|titre)\s*(\d)', caseSensitive: false)
      .firstMatch(style ?? '');
  if (style != null && RegExp(r'^(title|subtitle)$', caseSensitive: false).hasMatch(style)) {
    return DocBlock(DocBlockKind.heading, text, level: 1);
  }
  if (heading != null) {
    return DocBlock(DocBlockKind.heading, text, level: int.parse(heading.group(1)!).clamp(1, 3));
  }
  if (outline != null) {
    final lvl = int.tryParse(_attr(outline, 'val') ?? '') ?? 0;
    if (lvl < 9) return DocBlock(DocBlockKind.heading, text, level: (lvl + 1).clamp(1, 3));
  }
  final numPr = pPr == null ? null : _kid(pPr, 'numPr');
  if (numPr != null || RegExp(r'list', caseSensitive: false).hasMatch(style ?? '')) {
    final ilvl = numPr == null ? null : _kid(numPr, 'ilvl');
    return DocBlock(DocBlockKind.bullet, text,
        level: int.tryParse(ilvl == null ? '' : _attr(ilvl, 'val') ?? '') ?? 0);
  }
  return typedBullet(text) ?? DocBlock(DocBlockKind.paragraph, text);
}

/// A paragraph typed as a list item ("• Item", "- Item", "◦\tItem").
DocBlock? typedBullet(String text) {
  final m = RegExp(r'^([•◦▪●○■\-–*])[\s\t]+(\S.*)$', dotAll: true).firstMatch(text);
  if (m == null) return null;
  final level = '◦○'.contains(m.group(1)!) ? 1 : 0;
  return DocBlock(DocBlockKind.bullet, m.group(2)!.trim(), level: level);
}

// --- PowerPoint (.pptx) -----------------------------------------------------

DocContent _pptx(Archive zip, XmlDocument Function(String) part) {
  // Slide order comes from the presentation's list; file numbers can differ.
  final order = <String>[];
  try {
    final pres = part('ppt/presentation.xml');
    final rels = part('ppt/_rels/presentation.xml.rels');
    final targets = {
      for (final r in _all(rels, 'Relationship')) _attr(r, 'Id'): _attr(r, 'Target'),
    };
    for (final id in _all(pres, 'sldId')) {
      final target = targets[_relId(id)];
      if (target != null) order.add('ppt/${target.replaceFirst(RegExp(r'^/?ppt/'), '')}');
    }
  } on DocReadException {
    // Fall back to file numbers below.
  }
  if (order.isEmpty) {
    final names = [
      for (final f in zip.files)
        if (RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name)) f.name,
    ];
    int n(String s) => int.parse(RegExp(r'(\d+)\.xml$').firstMatch(s)!.group(1)!);
    names.sort((a, b) => n(a).compareTo(n(b)));
    order.addAll(names);
  }
  final pages = <DocPage>[];
  for (final name in order) {
    if (zip.findFile(name) == null) continue;
    final slide = part(name);
    String? title;
    final blocks = <DocBlock>[];
    for (final sp in _all(slide, 'sp')) {
      final ph = _all(sp, 'ph').firstOrNull;
      final type = ph == null ? null : _attr(ph, 'type');
      final isTitle = type == 'title' || type == 'ctrTitle';
      final body = _all(sp, 'txBody').firstOrNull;
      if (body == null) continue;
      for (final p in _kids(body, 'p')) {
        final text = _squash(_all(p, 't').map((t) => t.innerText).join());
        if (text.isEmpty) continue;
        if (isTitle && title == null) {
          title = text;
          continue;
        }
        final pPr = _kid(p, 'pPr');
        final lvl = int.tryParse(pPr == null ? '' : _attr(pPr, 'lvl') ?? '') ?? 0;
        final noBullet = pPr != null && _kid(pPr, 'buNone') != null;
        blocks.add(isTitle
            ? DocBlock(DocBlockKind.heading, text, level: 2)
            : noBullet || type == 'subTitle'
                ? DocBlock(DocBlockKind.paragraph, text)
                : DocBlock(DocBlockKind.bullet, text, level: lvl));
      }
    }
    for (final tr in _all(slide, 'tr')) {
      final cells = [
        for (final tc in _kids(tr, 'tc')) _squash(_all(tc, 't').map((t) => t.innerText).join(' ')),
      ];
      if (cells.any((c) => c.isNotEmpty)) blocks.add(DocBlock.row(cells));
    }
    pages.add(DocPage(title, blocks));
  }
  return DocContent(pages);
}

// --- Excel (.xlsx) ----------------------------------------------------------

DocContent _xlsx(XmlDocument workbook, XmlDocument? rels, XmlDocument? shared,
    XmlDocument Function(String) part) {
  final strings = <String>[
    if (shared != null)
      for (final si in _all(shared, 'si'))
        _all(si, 't').where((t) => t.parentElement?.name.local != 'rPh').map((t) => t.innerText).join(),
  ];
  final targets = <String?, String?>{
    if (rels != null)
      for (final r in _all(rels, 'Relationship')) _attr(r, 'Id'): _attr(r, 'Target'),
  };
  final pages = <DocPage>[];
  var index = 0;
  for (final sheet in _all(workbook, 'sheet')) {
    index++;
    final name = _attr(sheet, 'name') ?? 'Sheet $index';
    var target = targets[_relId(sheet)] ?? 'worksheets/sheet$index.xml';
    target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    final XmlDocument doc;
    try {
      doc = part(target);
    } on DocReadException {
      continue;
    }
    final rows = <DocBlock>[];
    for (final row in _all(doc, 'row')) {
      if (rows.length >= maxSheetRows) break;
      final cells = <int, String>{};
      var next = 0;
      for (final c in _kids(row, 'c')) {
        final col = _column(_attr(c, 'r')) ?? next;
        next = col + 1;
        if (col >= maxSheetCols) continue;
        final type = _attr(c, 't');
        final v = _kid(c, 'v')?.innerText;
        final value = switch (type) {
          's' => strings.elementAtOrNull(int.tryParse(v ?? '') ?? -1) ?? '',
          'inlineStr' => _all(c, 't').map((t) => t.innerText).join(),
          'b' => v == '1' ? 'TRUE' : 'FALSE',
          _ => _number(v ?? ''),
        };
        if (value.trim().isNotEmpty) cells[col] = value.trim();
      }
      if (cells.isEmpty) continue;
      final width = cells.keys.reduce((a, b) => a > b ? a : b) + 1;
      rows.add(DocBlock.row([for (var i = 0; i < width; i++) cells[i] ?? '']));
    }
    pages.add(DocPage(name, rows));
  }
  return DocContent(pages);
}

/// The 0-based column of a cell reference like "BC12".
int? _column(String? ref) {
  if (ref == null) return null;
  final letters = RegExp(r'^[A-Z]+').firstMatch(ref)?.group(0);
  if (letters == null) return null;
  var n = 0;
  for (final ch in letters.codeUnits) {
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

/// A stored number without float noise: "0.30000000000000004" → "0.3".
String _number(String v) {
  final d = double.tryParse(v);
  if (d == null || !v.contains('.')) return v;
  final s = double.parse(d.toStringAsPrecision(12)).toString();
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

// --- OpenDocument -----------------------------------------------------------

/// The words of an OpenDocument element: spaces (`<text:s text:c="3"/>`),
/// tabs and line breaks are elements there, and notes are left out.
String _odfText(XmlNode node) {
  final out = StringBuffer();
  void walk(XmlNode n) {
    for (final c in n.children) {
      if (c is XmlText || c is XmlCDATA) {
        out.write(c.value);
      } else if (c is XmlElement) {
        switch (c.name.local) {
          case 's':
            out.write(' ' * (int.tryParse(_attr(c, 'c') ?? '') ?? 1).clamp(1, 50));
          case 'tab':
            out.write('\t');
          case 'line-break':
            out.write('\n');
          case 'note' || 'annotation':
            break;
          default:
            walk(c);
        }
      }
    }
  }

  walk(node);
  return out.toString();
}

DocContent _odt(XmlDocument doc) {
  final text = _all(doc, 'text').where((e) => e.parentElement?.name.local == 'body').firstOrNull;
  if (text == null) return const DocContent([]);
  final blocks = <DocBlock>[];
  void walk(XmlElement e, int depth) {
    for (final c in e.childElements) {
      switch (c.name.local) {
        case 'h':
          final t = _squash(_odfText(c));
          final lvl = int.tryParse(_attr(c, 'outline-level') ?? '') ?? 1;
          if (t.isNotEmpty) blocks.add(DocBlock(DocBlockKind.heading, t, level: lvl.clamp(1, 3)));
        case 'p':
          final t = _squash(_odfText(c));
          if (t.isNotEmpty) {
            blocks.add(depth > 0
                ? DocBlock(DocBlockKind.bullet, t, level: depth - 1)
                : DocBlock(DocBlockKind.paragraph, t));
          }
        case 'list':
          walk(c, depth + 1);
        case 'list-item' || 'section':
          walk(c, depth);
        case 'table':
          for (final tr in _all(c, 'table-row')) {
            final cells = [for (final tc in _kids(tr, 'table-cell')) _squash(_odfText(tc))];
            if (cells.any((x) => x.isNotEmpty)) blocks.add(DocBlock.row(cells));
          }
      }
    }
  }

  walk(text, 0);
  return _sections(blocks);
}

DocContent _odp(XmlDocument doc) {
  final pages = <DocPage>[];
  for (final page in _all(doc, 'page')) {
    final blocks = <DocBlock>[];
    String? title;
    for (final frame in _all(page, 'frame')) {
      final cls = _attr(frame, 'class');
      for (final p in _all(frame, 'p')) {
        final t = _squash(_odfText(p));
        if (t.isEmpty) continue;
        if (cls == 'title' && title == null) {
          title = t;
        } else {
          blocks.add(DocBlock(
              _all(frame, 'list-item').isNotEmpty ? DocBlockKind.bullet : DocBlockKind.paragraph, t));
        }
      }
    }
    pages.add(DocPage(title ?? _attr(page, 'name'), blocks));
  }
  return DocContent(pages);
}

DocContent _ods(XmlDocument doc) {
  final pages = <DocPage>[];
  for (final table in _all(doc, 'table')) {
    final rows = <DocBlock>[];
    for (final tr in _all(table, 'table-row')) {
      if (rows.length >= maxSheetRows) break;
      final cells = <String>[];
      for (final tc in _kids(tr)) {
        if (tc.name.local != 'table-cell' && tc.name.local != 'covered-table-cell') continue;
        final repeat = (int.tryParse(_attr(tc, 'number-columns-repeated') ?? '') ?? 1).clamp(1, maxSheetCols);
        final v = _squash(_kids(tc, 'p').map(_odfText).join('\n'));
        for (var i = 0; i < repeat && cells.length < maxSheetCols; i++) {
          cells.add(v);
        }
      }
      while (cells.isNotEmpty && cells.last.isEmpty) {
        cells.removeLast();
      }
      if (cells.isNotEmpty) rows.add(DocBlock.row(cells));
    }
    pages.add(DocPage(_attr(table, 'name'), rows));
  }
  return DocContent(pages);
}
