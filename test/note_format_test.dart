import 'package:flutter_test/flutter_test.dart';
import 'package:knowledge/src/models/note_format.dart';

void main() {
  test('blocks: headings, lists, quotes, code and formulas', () {
    final blocks = parseNote('# Title\nSome **bold** text\n- one\n  - nested\n1. first\n'
        '> quoted\n```py\nprint(1)\n```\n\$\$a^2\$\$\n---');
    expect(blocks.map((b) => b.runtimeType.toString()), [
      'HeadingBlock', 'ParagraphBlock', 'ListItemBlock', 'ListItemBlock', 'ListItemBlock',
      'QuoteBlock', 'CodeBlock', 'MathBlock', 'DividerBlock',
    ]);
    expect((blocks[3] as ListItemBlock).depth, 1);
    expect((blocks[4] as ListItemBlock).number, 1);
    expect((blocks[6] as CodeBlock).language, 'py');
    expect((blocks[6] as CodeBlock).code, 'print(1)');
    expect((blocks[7] as MathBlock).tex, 'a^2');
  });

  test('inline styles', () {
    final runs = parseInline(r'A **bold *both*** `x = 1` and $E=mc^2$ ~~gone~~');
    String describe(Inline r) =>
        '${r.text}:${r.bold ? 'b' : ''}${r.italic ? 'i' : ''}${r.code ? 'c' : ''}${r.math ? 'm' : ''}${r.strike ? 's' : ''}';
    expect(runs.map(describe).where((d) => !d.startsWith(' ')).toList(),
        ['A :', 'bold :b', 'both:bi', 'x = 1:c', 'E=mc^2:m', 'gone:s']);
  });

  test('ordinary text is left alone', () {
    for (final text in [
      r'It costs $5 and $10.',
      'snake_case_name and 2 * 3 * 4',
      'The year 1945. The war ended.',
      "O'zbekiston va o‘zbek tili",
    ]) {
      expect(plainText(text), text, reason: text);
    }
    expect(hasFormatting(r'It costs $5 and $10.'), isFalse);
  });

  test('plain text drops the marks', () {
    expect(plainText('**Mitochondria** make *ATP*\n- fast\n- small'),
        'Mitochondria make ATP\nfast\nsmall');
    expect(plainText(r'Speed: $v = d/t$'), 'Speed: v = d/t');
  });

  test('more Markdown: __bold__, deep headings, + bullets, checklists, links', () {
    for (final text in [
      '__bold__', '#### Deep', '+ plus', '- [ ] task', '[docs](https://flutter.dev)',
    ]) {
      expect(hasFormatting(text), isTrue, reason: text);
    }
    final bold = parseInline('a __strong__ word');
    expect(bold.where((r) => r.bold).map((r) => r.text), ['strong']);
    expect(bold.any((r) => r.italic), isFalse);

    final blocks = parseNote('#### Deep\n+ plus\n- [ ] todo\n- [x] done');
    expect((blocks[0] as HeadingBlock).level, 4);
    expect((blocks[1] as ListItemBlock).checked, isNull);
    expect((blocks[2] as ListItemBlock).checked, isFalse);
    expect((blocks[3] as ListItemBlock).checked, isTrue);
    expect(plainText((blocks[2] as ListItemBlock).inlines.map((r) => r.text).join()), 'todo');

    final link = parseInline('See [the **docs**](https://flutter.dev).');
    expect(link.where((r) => r.link).map((r) => r.text).join(), 'the docs');
    expect(link.firstWhere((r) => r.text == 'docs').bold, isTrue);
    expect(plainText('See [the docs](https://flutter.dev).'), 'See the docs.');
    // Plain brackets and words joined by underscores stay as typed.
    expect(plainText('a [note] here and snake__case'), 'a [note] here and snake__case');
    expect(plainText('The _____ runs in the mitochondria.'), 'The _____ runs in the mitochondria.');
    expect(hasFormatting('The _____ runs here.'), isFalse);
  });
}
