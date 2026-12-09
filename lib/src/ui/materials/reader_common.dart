import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../materials/course_material.dart';

/// What the reader does with a marked passage.
enum ReaderAction { highlight, note, explain }

/// A marked passage: its words and where it is.
class ReaderSelection {
  const ReaderSelection({required this.text, required this.page, this.start, this.end});

  final String text;
  final int page;

  /// In a PDF, where the passage is in the page's text.
  final int? start;
  final int? end;
}

/// Lets the reader screen move a view and read its pages' text.
class ReaderViewController {
  Future<void> Function(int page)? _goTo;
  Future<String> Function(int page)? _pageText;

  void attach({
    required Future<void> Function(int page) goTo,
    required Future<String> Function(int page) pageText,
  }) {
    _goTo = goTo;
    _pageText = pageText;
  }

  Future<void> goTo(int page) async => _goTo?.call(page);
  Future<String> pageText(int page) async => await _pageText?.call(page) ?? '';
}

/// Highlight colours: plain marks, and passages already turned into notes.
Color highlightColor(BuildContext context, {required bool noted}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (noted) return dark ? const Color(0x5539C27A) : const Color(0x6650D890);
  return dark ? const Color(0x66E0B400) : const Color(0x88FFE14D);
}

/// The reading-tool buttons added to a text-selection menu.
List<ContextMenuButtonItem> readerMenuItems(
  BuildContext context, {
  required void Function(ReaderAction action) onAction,
}) {
  final s = context.s;
  return [
    ContextMenuButtonItem(label: s.highlight, onPressed: () => onAction(ReaderAction.highlight)),
    ContextMenuButtonItem(label: s.makeNote, onPressed: () => onAction(ReaderAction.note)),
    ContextMenuButtonItem(label: s.explain, onPressed: () => onAction(ReaderAction.explain)),
  ];
}

/// [text] with each phrase of [marks] found in it drawn marked. A mark may
/// span lines; each of its lines is looked for on its own.
List<TextSpan> markedSpans(
  String text,
  List<MaterialHighlight> marks,
  TextStyle style,
  BuildContext context,
) {
  if (marks.isEmpty || text.isEmpty) return [TextSpan(text: text, style: style)];
  final lower = text.toLowerCase();
  final ranges = <(int, int, bool)>[];
  for (final m in marks) {
    for (final raw in m.text.split('\n')) {
      final needle = raw.trim().toLowerCase();
      if (needle.length < 2) continue;
      var from = 0;
      while (true) {
        final at = lower.indexOf(needle, from);
        if (at < 0) break;
        ranges.add((at, at + needle.length, m.noteMade));
        from = at + needle.length;
      }
    }
  }
  if (ranges.isEmpty) return [TextSpan(text: text, style: style)];
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <TextSpan>[];
  var cursor = 0;
  for (final (start, end, noted) in ranges) {
    if (end <= cursor) continue;
    final s = start < cursor ? cursor : start;
    if (s > cursor) out.add(TextSpan(text: text.substring(cursor, s), style: style));
    out.add(TextSpan(
      text: text.substring(s, end),
      style: style.copyWith(backgroundColor: highlightColor(context, noted: noted)),
    ));
    cursor = end;
  }
  if (cursor < text.length) out.add(TextSpan(text: text.substring(cursor), style: style));
  return out;
}
