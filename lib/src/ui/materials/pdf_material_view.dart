import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../l10n/app_strings.dart';
import '../../materials/course_material.dart';
import '../../materials/material_providers.dart';
import 'reader_common.dart';

/// A PDF with selectable text, its highlights drawn on the pages, and the
/// reading tools in the selection menu.
class PdfMaterialView extends StatefulWidget {
  const PdfMaterialView({
    super.key,
    required this.material,
    this.path,
    this.bytes,
    required this.controller,
    required this.onPage,
    required this.onAction,
    required this.pageNotes,
    required this.onPageNotes,
  });

  final CourseMaterial material;

  /// The file on disk, or its [bytes] when there is no file.
  final String? path;
  final Uint8List? bytes;
  final ReaderViewController controller;
  final void Function(int page, int total) onPage;
  final void Function(ReaderAction action, ReaderSelection selection) onAction;

  /// Each page's notes state, for its corner button.
  final ValueListenable<Map<int, PageNoteState>> pageNotes;

  /// Take notes from a whole page.
  final void Function(int page) onPageNotes;

  @override
  State<PdfMaterialView> createState() => _PdfMaterialViewState();
}

class _PdfMaterialViewState extends State<PdfMaterialView> {
  final _pdf = PdfViewerController();
  final Map<int, PdfPageText> _texts = {};
  final Set<int> _loading = {};
  int _total = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.attach(goTo: _goTo, pageText: _pageText);
  }

  @override
  void didUpdateWidget(PdfMaterialView old) {
    super.didUpdateWidget(old);
    if (old.material.highlights != widget.material.highlights && _pdf.isReady) _pdf.invalidate();
  }

  Future<void> _goTo(int page) async {
    if (_pdf.isReady) await _pdf.goToPage(pageNumber: page.clamp(1, _total.clamp(1, 1 << 30)));
  }

  Future<PdfPageText?> _text(int page) async {
    final cached = _texts[page];
    if (cached != null || !_pdf.isReady) return cached;
    final pages = _pdf.document.pages;
    if (page < 1 || page > pages.length) return null;
    final text = await pages[page - 1].loadStructuredText(ensureLoaded: true);
    return _texts[page] = text;
  }

  Future<String> _pageText(int page) async => (await _text(page))?.fullText ?? '';

  Future<void> _act(PdfViewerContextMenuBuilderParams params, ReaderAction action) async {
    final delegate = params.textSelectionDelegate;
    final ranges = await delegate.getSelectedTextRanges();
    params.dismissContextMenu();
    if (ranges.isEmpty) return;
    final text = ranges.map((r) => r.text).join('\n').trim();
    // A mark is kept on one page: the one the selection starts on.
    final first = ranges.first;
    final onFirst = ranges.where((r) => r.pageNumber == first.pageNumber).toList();
    await delegate.clearTextSelection();
    if (text.isEmpty) return;
    widget.onAction(
      action,
      ReaderSelection(
        text: text,
        page: first.pageNumber,
        start: onFirst.first.start,
        end: onFirst.last.end,
      ),
    );
  }

  /// The page under a point of the viewer (where the menu was opened).
  int? _pageAt(Offset local) {
    if (!_pdf.isReady) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox) return null;
    final doc = _pdf.globalToDocument(box.localToGlobal(local));
    if (doc == null) return null;
    return _pdf.getPdfPageHitTestResult(doc, useDocumentLayoutCoordinates: true)?.page.pageNumber;
  }

  /// Draws the page's highlights: one rounded box per line of each mark.
  void _paint(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    final marks = [
      for (final h in widget.material.highlights)
        if (h.page == page.pageNumber && h.start != null && h.end != null) h,
    ];
    if (marks.isEmpty) return;
    final text = _texts[page.pageNumber];
    if (text == null) {
      if (_loading.add(page.pageNumber)) {
        _text(page.pageNumber).then((_) {
          _loading.remove(page.pageNumber);
          if (mounted && _pdf.isReady) _pdf.invalidate();
        });
      }
      return;
    }
    for (final h in marks) {
      final paint = Paint()..color = highlightColor(context, noted: h.noteMade);
      final end = h.end!.clamp(0, text.charRects.length);
      Rect? line;
      for (var i = h.start!.clamp(0, end); i < end; i++) {
        final r = text.charRects[i].toRectInDocument(page: page, pageRect: pageRect);
        if (r.isEmpty && r.width == 0) continue;
        if (line != null && (r.center.dy - line.center.dy).abs() < line.height * 0.6 && r.left >= line.left - 2) {
          line = line.expandToInclude(r);
        } else {
          if (line != null) canvas.drawRRect(RRect.fromRectAndRadius(line.inflate(1), const Radius.circular(2)), paint);
          line = r;
        }
      }
      if (line != null) canvas.drawRRect(RRect.fromRectAndRadius(line.inflate(1), const Radius.circular(2)), paint);
    }
  }

  @override
  Widget build(BuildContext context) {
    final params = PdfViewerParams(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      textSelectionParams: const PdfTextSelectionParams(showContextMenuAutomatically: true),
      onViewerReady: (document, controller) {
        _total = document.pages.length;
        final start = widget.material.lastPage.clamp(1, _total);
        widget.onPage(start, _total);
        if (start > 1) controller.goToPage(pageNumber: start, duration: Duration.zero);
      },
      onPageChanged: (page) {
        if (page != null && _total > 0) widget.onPage(page, _total);
      },
      customizeContextMenuItems: (params, items) {
        if (params.textSelectionDelegate.hasSelectedText) {
          items.addAll(readerMenuItems(context, onAction: (a) => _act(params, a)));
        }
        final page = _pageAt(params.anchorA) ?? _pdf.pageNumber;
        if (page != null) {
          items.add(ContextMenuButtonItem(
            label: context.s.takeNotesFromPage,
            onPressed: () {
              params.dismissContextMenu();
              widget.onPageNotes(page);
            },
          ));
        }
      },
      pageOverlaysBuilder: (context, pageRect, page) => [
        Positioned(
          top: 8,
          right: 8,
          child: PageNotesChip(
            page: page.pageNumber,
            states: widget.pageNotes,
            noted: widget.material.notedPages.contains(page.pageNumber),
            onTap: () => widget.onPageNotes(page.pageNumber),
          ),
        ),
      ],
      pagePaintCallbacks: [_paint],
    );
    final path = widget.path;
    return path != null
        ? PdfViewer.file(path, controller: _pdf, params: params)
        : PdfViewer.data(widget.bytes ?? Uint8List(0),
            sourceName: widget.material.name, controller: _pdf, params: params);
  }
}
