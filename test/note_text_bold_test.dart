import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:knowledge/src/ui/widgets/note_text.dart';

/// The weight [word] is drawn with.
FontWeight? weightOf(WidgetTester tester, String word) {
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    FontWeight? found;
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text == word) {
        found = span.style?.fontWeight;
        return false;
      }
      return true;
    });
    if (found != null) return found;
  }
  return null;
}

void main() {
  testWidgets('bold stands out on a heavy card prompt', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NoteText(
          text: 'Cells make **ATP**',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
      ),
    ));
    expect(weightOf(tester, 'ATP'), FontWeight.w700);
    expect(weightOf(tester, 'Cells make '), FontWeight.w400);
  });

  testWidgets('a heavy prompt without bold keeps its weight', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: NoteText(
          text: 'Cells make *ATP*',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
      ),
    ));
    expect(weightOf(tester, 'Cells make '), FontWeight.w600);
  });
}
