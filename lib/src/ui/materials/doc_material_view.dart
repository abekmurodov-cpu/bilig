import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../materials/course_material.dart';
import '../../materials/doc_extract.dart';
import '../../materials/material_providers.dart';
import 'reader_common.dart';

/// A Word, PowerPoint, Excel, OpenDocument or text file read as pages of
/// selectable text, one page (a slide, a sheet, a section) at a time.
class DocMaterialView extends StatefulWidget {
  const DocMaterialView({
    super.key,
    required this.material,
    required this.content,
    required this.controller,
    required this.onPage,
    required this.onAction,
    required this.pageNotes,
    required this.onPageNotes,
  });

  final CourseMaterial material;
  final DocContent content;
  final ReaderViewController controller;
  final void Function(int page, int total) onPage;
  final void Function(ReaderAction action, ReaderSelection selection) onAction;

  /// Each page's notes state, for its corner button.
  final ValueListenable<Map<int, PageNoteState>> pageNotes;

  /// Take notes from a whole page.
  final void Function(int page) onPageNotes;

  @override
  State<DocMaterialView> createState() => _DocMaterialViewState();
}

class _DocMaterialViewState extends State<DocMaterialView> {
  late int _page;
  String _selected = '';
  final _scroll = ScrollController();
  final _focus = FocusNode();

  int get _total => widget.content.pages.length;

  @override
  void initState() {
    super.initState();
    _page = widget.material.lastPage.clamp(1, _total.clamp(1, 1 << 30));
    widget.controller.attach(goTo: _goTo, pageText: _pageText);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onPage(_page, _total));
  }

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _goTo(int page) async {
    final p = page.clamp(1, _total);
    if (p == _page) return;
    setState(() {
      _page = p;
      _selected = '';
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    widget.onPage(_page, _total);
  }

  Future<String> _pageText(int page) async =>
      page >= 1 && page <= _total ? widget.content.pages[page - 1].text : '';

  void _act(ReaderAction action) {
    final text = _selected.trim();
    if (text.isEmpty) return;
    widget.onAction(action, ReaderSelection(text: text, page: _page));
  }

  String _pageLabel(BuildContext context, int n) => switch (widget.material.extension) {
        'pptx' || 'odp' => context.s.slideN(n),
        'xlsx' || 'ods' => widget.content.pages[n - 1].title ?? context.s.sectionN(n),
        _ => context.s.sectionN(n),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final page = widget.content.pages[_page - 1];
    final marks = [for (final h in widget.material.highlights) if (h.page == _page) h];
    final base = theme.textTheme.bodyLarge!.copyWith(fontSize: 17, height: 1.6);

    Widget block(DocBlock b) {
      switch (b.kind) {
        case DocBlockKind.heading:
          final style = base.copyWith(
            fontSize: switch (b.level) { 1 => 24.0, 2 => 20.0, _ => 18.0 },
            fontWeight: FontWeight.w700,
            height: 1.3,
          );
          return Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text.rich(TextSpan(children: markedSpans(b.text, marks, style, context))),
          );
        case DocBlockKind.bullet:
          return Padding(
            padding: EdgeInsets.only(left: 6 + b.level * 20.0, bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  child: Text(const ['•', '◦', '▪'][b.level.clamp(0, 2)],
                      style: base.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
                ),
                Expanded(child: Text.rich(TextSpan(children: markedSpans(b.text, marks, base, context)))),
              ],
            ),
          );
        case DocBlockKind.paragraph:
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text.rich(TextSpan(children: markedSpans(b.text, marks, base, context))),
          );
        case DocBlockKind.row:
          return const SizedBox.shrink();
      }
    }

    // Consecutive rows make one table.
    final children = <Widget>[];
    final rows = <DocBlock>[];
    void flushTable() {
      if (rows.isEmpty) return;
      children.add(_Table(rows: List.of(rows), marks: marks, style: base.copyWith(fontSize: 14.5, height: 1.4)));
      rows.clear();
    }

    for (final b in page.blocks) {
      if (b.kind == DocBlockKind.row) {
        rows.add(b);
      } else {
        flushTable();
        children.add(block(b));
      }
    }
    flushTable();

    final title = page.title;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowRight && _page < _total) {
          _goTo(_page + 1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft && _page > 1) {
          _goTo(_page - 1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(
        children: [
          Expanded(
            child: SelectionArea(
              onSelectionChanged: (content) => _selected = content?.plainText ?? '',
              contextMenuBuilder: (context, state) {
                final items = [
                  ...state.contextMenuButtonItems,
                  if (_selected.trim().isNotEmpty)
                    ...readerMenuItems(context, onAction: (a) {
                      state.hideToolbar();
                      _act(a);
                      state.clearSelection();
                    }),
                  ContextMenuButtonItem(
                    label: context.s.takeNotesFromPage,
                    onPressed: () {
                      state.hideToolbar();
                      state.clearSelection();
                      widget.onPageNotes(_page);
                    },
                  ),
                ];
                return AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: state.contextMenuAnchors,
                  buttonItems: items,
                );
              },
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 96 + MediaQuery.paddingOf(context).bottom),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: PageNotesChip(
                              page: _page,
                              states: widget.pageNotes,
                              noted: widget.material.notedPages.contains(_page),
                              onTap: () => widget.onPageNotes(_page),
                            ),
                          ),
                          if (title != null && !widget.material.extension.startsWith('xls'))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text.rich(TextSpan(
                                  children: markedSpans(
                                      title,
                                      marks,
                                      base.copyWith(fontSize: 24, fontWeight: FontWeight.w700, height: 1.3),
                                      context))),
                            ),
                          if (children.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 40),
                              child: Text('—',
                                  textAlign: TextAlign.center,
                                  style: base.copyWith(color: scheme.outline)),
                            ),
                          ...children,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_total > 1)
            Material(
              color: scheme.surfaceContainer,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: _page > 1 ? () => _goTo(_page - 1) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          '${_pageLabel(context, _page)} · $_page / $_total',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: _page < _total ? () => _goTo(_page + 1) : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Spreadsheet or document table rows, scrolling sideways when wide.
class _Table extends StatelessWidget {
  const _Table({required this.rows, required this.marks, required this.style});

  final List<DocBlock> rows;
  final List<MaterialHighlight> marks;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = rows.map((r) => r.cells.length).fold(0, (a, b) => a > b ? a : b);
    if (width == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: scheme.outlineVariant, width: 0.6),
          children: [
            for (var r = 0; r < rows.length; r++)
              TableRow(
                decoration: BoxDecoration(color: r == 0 ? scheme.surfaceContainerHighest : null),
                children: [
                  for (var c = 0; c < width; c++)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Text.rich(TextSpan(
                          children: markedSpans(
                            c < rows[r].cells.length ? rows[r].cells[c] : '',
                            marks,
                            r == 0 ? style.copyWith(fontWeight: FontWeight.w600) : style,
                            context,
                          ),
                        )),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
