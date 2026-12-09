import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../l10n/app_strings.dart';
import '../../llm/llm_provider.dart';
import '../../llm/llm_providers.dart';
import '../../materials/course_material.dart';
import '../../materials/doc_extract.dart';
import '../../materials/material_providers.dart';
import '../../models/knowledge_item.dart';
import '../../providers/knowledge_providers.dart';
import '../widgets/item_tile.dart';
import '../widgets/note_detail_sheet.dart';
import '../widgets/note_text.dart';
import 'doc_material_view.dart';
import 'pdf_material_view.dart';
import 'reader_common.dart';

const _uuid = Uuid();

/// Reads one course material with the reading tools: highlight, make a note,
/// explain, and notes from the pages the student picks.
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({super.key, required this.materialId});

  final String materialId;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  final _view = ReaderViewController();
  late final Future<_Loaded> _loaded;

  /// The document's pages as text (not for PDFs), for the page picker.
  DocContent? _content;

  /// Notes being made from picked pages, while it runs.
  final _run = ValueNotifier<_PageRun?>(null);
  int _page = 1;
  int _total = 0;
  Timer? _savePage;

  CourseMaterial get _material =>
      ref.read(materialsProvider.notifier).byId(widget.materialId) ?? _initial;
  late final CourseMaterial _initial;

  ReadingAssistant get _assistant =>
      ReadingAssistant(ProviderScope.containerOf(context, listen: false), _material);

  @override
  void initState() {
    super.initState();
    _initial = ref.read(materialsProvider.notifier).byId(widget.materialId)!;
    _page = _initial.lastPage;
    _loaded = _load();
    unawaited(ref.read(materialsProvider.notifier).put(_initial.copyWith(openedAt: DateTime.now())));
  }

  @override
  void dispose() {
    _savePage?.cancel();
    _run.value?.cancelled = true;
    _run.dispose();
    super.dispose();
  }

  Future<_Loaded> _load() async {
    final m = _initial;
    final notifier = ref.read(materialsProvider.notifier);
    if (m.kind == MaterialKind.pdf) {
      final path = await notifier.pathOf(m);
      return _Loaded(path: path, bytes: path == null ? await notifier.bytesOf(m) : null);
    }
    final bytes = await notifier.bytesOf(m);
    if (bytes == null) throw DocReadException(mounted ? context.s.fileMissing : 'The file is missing.');
    if (m.kind == MaterialKind.image) return _Loaded(bytes: bytes);
    final content = await compute(_extract, (bytes, m.extension));
    _content = content;
    return _Loaded(content: content);
  }

  // --- Pages -----------------------------------------------------------------

  void _onPage(int page, int total) {
    final first = _total == 0;
    setState(() {
      _page = page;
      _total = total;
    });
    final m = _material;
    if (first && m.pageCount != total) {
      ref.read(materialsProvider.notifier).put(m.copyWith(pageCount: total));
    }
    _savePage?.cancel();
    _savePage = Timer(const Duration(seconds: 1), () {
      final now = _material;
      if (now.lastPage != _page) ref.read(materialsProvider.notifier).put(now.copyWith(lastPage: _page));
    });
  }

  /// Asks which pages to make notes from, then makes them.
  Future<void> _pickPages() async {
    final strings = context.s;
    if (ref.read(llmProvider) == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(strings.readingNeedsAi)));
      return;
    }
    if (_run.value != null || _total == 0) return;
    final content = _content;
    final pages = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PagePicker(
        total: _total,
        current: _page,
        noted: _material.notedPages,
        label: (n) => _pageLabel(n),
        preview: content == null ? null : (n) => _previewOf(content.pages[n - 1]),
      ),
    );
    if (pages == null || pages.isEmpty || !mounted) return;
    await _notePages(pages);
  }

  String _pageLabel(int n) {
    final title = _content?.pages[n - 1].title;
    return switch (_material.extension) {
      'pptx' || 'odp' => title == null ? context.s.slideN(n) : '${context.s.slideN(n)} · $title',
      'xlsx' || 'ods' => title ?? context.s.sectionN(n),
      'pdf' => context.s.pageN(n),
      _ => context.s.sectionN(n),
    };
  }

  static String _previewOf(DocPage page) {
    final text = page.blocks.map((b) => b.plain).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > 90 ? '${text.substring(0, 90)}…' : text;
  }

  /// Makes notes from [pages] one at a time, then offers to undo them all.
  Future<void> _notePages(List<int> pages) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final assistant = _assistant;
    final run = _PageRun(pages);
    _run.value = run;
    final ids = <String>[];
    var used = 0;
    String? error;
    for (final page in pages) {
      if (run.cancelled) break;
      run.page = page;
      _run.value = run.copy();
      try {
        final text = await _view.pageText(page);
        if (text.trim().length >= 40) {
          ids.addAll(await assistant.notesFromPage(text, page: page));
          used++;
          final m = _material;
          await ref.read(materialsProvider.notifier).put(m.copyWith(notedPages: {...m.notedPages, page}));
        }
      } catch (e) {
        error = '$e';
        break;
      }
      run.done++;
      if (mounted) _run.value = run.copy();
    }
    if (!mounted) return;
    _run.value = null;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(error ??
          (used == 0
              ? strings.pageTooShort
              : ids.isEmpty
                  ? strings.alreadyNoted
                  : strings.notesFromPagesDone(ids.length, used))),
      action: ids.isEmpty
          ? null
          : SnackBarAction(label: strings.undo, onPressed: () => assistant.undo(ids)),
      duration: const Duration(seconds: 8),
    ));
  }

  // --- Reading tools ---------------------------------------------------------

  Future<void> _onAction(ReaderAction action, ReaderSelection sel) async {
    switch (action) {
      case ReaderAction.highlight:
        await _addHighlight(sel);
      case ReaderAction.note:
        await _makeNote(sel);
      case ReaderAction.explain:
        await _explain(sel);
    }
  }

  Future<MaterialHighlight> _addHighlight(ReaderSelection sel, {bool noted = false}) async {
    final m = _material;
    // The same passage marked again just updates its colour.
    final existing = m.highlights.where((h) => h.page == sel.page && h.text == sel.text).firstOrNull;
    final h = existing?.copyWith(noteMade: noted || existing.noteMade) ??
        MaterialHighlight(
          id: _uuid.v4(),
          page: sel.page,
          start: sel.start,
          end: sel.end,
          text: sel.text,
          noteMade: noted,
          createdAt: DateTime.now(),
        );
    await ref.read(materialsProvider.notifier).put(m.copyWith(highlights: [
      for (final x in m.highlights)
        if (x.id != h.id) x,
      h,
    ]));
    return h;
  }

  Future<void> _removeHighlight(MaterialHighlight h) async {
    final m = _material;
    await ref.read(materialsProvider.notifier).put(
        m.copyWith(highlights: [for (final x in m.highlights) if (x.id != h.id) x]));
  }

  Future<void> _makeNote(ReaderSelection sel) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final aiOn = ref.read(llmProvider) != null;
    messenger.hideCurrentSnackBar();
    if (aiOn) {
      messenger.showSnackBar(SnackBar(
        content: Row(children: [
          const CupertinoActivityIndicator(),
          const SizedBox(width: 12),
          Text(strings.makingNote),
        ]),
        duration: const Duration(seconds: 30),
      ));
    }
    try {
      final context = await _view.pageText(sel.page);
      final ids = await _assistant.notesFrom(sel.text, context: context, page: sel.page);
      await _addHighlight(sel, noted: true);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(ids.isEmpty
            ? strings.alreadyNoted
            : aiOn
                ? strings.notesMadeFrom(ids.length)
                : strings.noteSavedNoAi),
        action: ids.isEmpty
            ? null
            : SnackBarAction(label: strings.undo, onPressed: () => _assistant.undo(ids)),
      ));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _explain(ReaderSelection sel) async {
    final strings = context.s;
    if (ref.read(llmProvider) == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(strings.readingNeedsAi)));
      return;
    }
    final pageText = await _view.pageText(sel.page);
    if (!mounted) return;
    final answer = _assistant.explain(sel.text, context: pageText);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => _ExplainSheet(
        passage: sel.text,
        answer: answer,
        onSave: () {
          Navigator.pop(sheet);
          _makeNote(sel);
        },
      ),
    );
  }

  // --- Panels ------------------------------------------------------------------

  void _showHighlights() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Consumer(builder: (context, ref, _) {
        final m = ref.watch(materialsProvider.select((s) => s.asData?.value.where((x) => x.id == widget.materialId).firstOrNull)) ?? _material;
        final list = [...m.highlights]..sort((a, b) => a.page != b.page ? a.page.compareTo(b.page) : a.createdAt.compareTo(b.createdAt));
        final strings = context.s;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.92,
          builder: (context, scroll) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(children: [
                  Text(strings.highlights, style: Theme.of(context).textTheme.titleLarge),
                  const Spacer(),
                  Text(strings.highlightsCount(list.length), style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(strings.noHighlights, textAlign: TextAlign.center),
                        ),
                      )
                    : ListView.separated(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final h = list[i];
                          return ListTile(
                            leading: Container(
                              width: 6,
                              height: 36,
                              decoration: BoxDecoration(
                                color: highlightColor(context, noted: h.noteMade).withValues(alpha: 1),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            title: Text(h.text, maxLines: 3, overflow: TextOverflow.ellipsis),
                            subtitle: Text([
                              if (_total > 1) strings.pageOf(h.page, _total),
                              if (h.noteMade) '✓ ${strings.makeNote}',
                            ].join(' · ')),
                            onTap: () {
                              Navigator.pop(sheet);
                              _view.goTo(h.page);
                            },
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) {
                                final sel = ReaderSelection(text: h.text, page: h.page, start: h.start, end: h.end);
                                switch (v) {
                                  case 'note':
                                    Navigator.pop(sheet);
                                    _makeNote(sel);
                                  case 'explain':
                                    Navigator.pop(sheet);
                                    _explain(sel);
                                  case 'copy':
                                    Clipboard.setData(ClipboardData(text: h.text));
                                  default:
                                    _removeHighlight(h);
                                }
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(value: 'note', child: Text(strings.makeNote)),
                                PopupMenuItem(value: 'explain', child: Text(strings.explain)),
                                PopupMenuItem(value: 'copy', child: Text(strings.copy)),
                                PopupMenuItem(value: 'remove', child: Text(strings.removeHighlight)),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      }),
    );
  }

  void _showNotes() {
    final tag = materialTag(_material);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Consumer(builder: (context, ref, _) {
        final notes = [
          for (final n in ref.watch(knowledgeListProvider).asData?.value ?? const <KnowledgeItem>[])
            if (n.category == _material.category && n.tags.contains(tag)) n,
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.92,
          builder: (context, scroll) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(children: [
                  Expanded(
                    child: Text(context.s.notesFromMaterial,
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  Text('${notes.length}', style: Theme.of(context).textTheme.titleMedium),
                ]),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: notes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => ItemTile(
                    item: notes[i],
                    showCategory: false,
                    onTap: () => showNoteDetailSheet(context, notes[i]),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Future<void> _notesFromImage(Uint8List bytes) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final llm = ref.read(llmProvider);
    if (llm == null || !llm.canReadImages) {
      messenger.showSnackBar(SnackBar(content: Text(strings.readingNeedsAi)));
      return;
    }
    messenger.showSnackBar(SnackBar(
      content: Row(children: [
        const CupertinoActivityIndicator(),
        const SizedBox(width: 12),
        Text(strings.makingNote),
      ]),
      duration: const Duration(minutes: 1),
    ));
    try {
      final drafts = await llm.notesFromImage(Attachment.image(bytes));
      final ids = await _assistant.save(drafts, page: 1);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(ids.isEmpty ? strings.alreadyNoted : strings.notesMadeFrom(ids.length)),
        action: ids.isEmpty ? null : SnackBarAction(label: strings.undo, onPressed: () => _assistant.undo(ids)),
      ));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  // --- Build -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    final m = ref.watch(materialsProvider.select(
            (s) => s.asData?.value.where((x) => x.id == widget.materialId).firstOrNull)) ??
        _initial;
    final tag = materialTag(m);
    final noteCount = ref.watch(knowledgeListProvider.select((s) => (s.asData?.value ?? const <KnowledgeItem>[])
        .where((n) => n.category == m.category && n.tags.contains(tag))
        .length));
    final aiOn = ref.watch(llmProvider) != null;
    final isImage = m.kind == MaterialKind.image;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_total > 1)
              Text(strings.pageOf(_page, _total),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          if (!isImage)
            IconButton(
              tooltip: strings.notesFromPages,
              onPressed: _pickPages,
              icon: Icon(Icons.auto_awesome_outlined, color: aiOn ? null : theme.disabledColor),
            ),
          if (!isImage)
            IconButton(
              tooltip: strings.highlights,
              onPressed: _showHighlights,
              icon: Badge(
                isLabelVisible: m.highlights.isNotEmpty,
                label: Text('${m.highlights.length}'),
                child: const Icon(Icons.border_color_outlined),
              ),
            ),
          IconButton(
            tooltip: strings.notesFromMaterial,
            onPressed: _showNotes,
            icon: Badge(
              isLabelVisible: noteCount > 0,
              label: Text('$noteCount'),
              child: const Icon(Icons.style_outlined),
            ),
          ),
        ],
      ),
      body: FutureBuilder<_Loaded>(
        future: _loaded,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text('${snap.error}\n\n${strings.cantPreview}', textAlign: TextAlign.center),
              ),
            );
          }
          final data = snap.data;
          if (data == null) return const Center(child: CupertinoActivityIndicator());
          final Widget view;
          if (m.kind == MaterialKind.pdf) {
            view = PdfMaterialView(
              material: m,
              path: data.path,
              bytes: data.bytes,
              controller: _view,
              onPage: _onPage,
              onAction: _onAction,
            );
          } else if (isImage) {
            view = Stack(children: [
              Positioned.fill(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(child: Image.memory(data.bytes!, fit: BoxFit.contain)),
                ),
              ),
              Positioned(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
                left: 0,
                right: 0,
                child: Center(
                  child: FilledButton.icon(
                    onPressed: () => _notesFromImage(data.bytes!),
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(strings.makeNote),
                  ),
                ),
              ),
            ]);
          } else {
            final content = data.content!;
            view = content.isEmpty
                ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(strings.cantPreview, textAlign: TextAlign.center)))
                : DocMaterialView(
                    material: m,
                    content: content,
                    controller: _view,
                    onPage: _onPage,
                    onAction: _onAction,
                  );
          }
          return Stack(children: [
            Positioned.fill(child: view),
            if (!isImage)
              Positioned(
                top: 10,
                left: 0,
                right: 0,
                child: Center(
                  child: _PageRunPill(run: _run),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

DocContent _extract((Uint8List, String) args) => extractDocument(args.$1, args.$2);

class _Loaded {
  const _Loaded({this.path, this.bytes, this.content});

  final String? path;
  final Uint8List? bytes;
  final DocContent? content;
}

/// Notes being made from picked pages: which, how far, and whether to stop.
class _PageRun {
  _PageRun(this.pages);

  final List<int> pages;
  int done = 0;
  int? page;
  bool cancelled = false;

  _PageRun copy() => _PageRun(pages)
    ..done = done
    ..page = page
    ..cancelled = cancelled;
}

/// Shows progress while notes are made from picked pages, with Cancel.
class _PageRunPill extends StatelessWidget {
  const _PageRunPill({required this.run});

  final ValueNotifier<_PageRun?> run;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<_PageRun?>(
      valueListenable: run,
      builder: (context, r, _) {
        if (r == null) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.97),
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 8)],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const CupertinoActivityIndicator(radius: 7),
            const SizedBox(width: 10),
            Text(strings.notingPage(r.page ?? r.pages.first, r.done, r.pages.length),
                style: Theme.of(context).textTheme.labelMedium),
            TextButton(
              onPressed: r.cancelled
                  ? null
                  : () {
                      // Stops after the page being read now.
                      run.value?.cancelled = true;
                      run.value = run.value?.copy();
                    },
              child: Text(strings.cancel),
            ),
          ]),
        );
      },
    );
  }
}

/// Lets the student tick the pages to make notes from, or type a range.
class _PagePicker extends StatefulWidget {
  const _PagePicker({
    required this.total,
    required this.current,
    required this.noted,
    required this.label,
    this.preview,
  });

  final int total;
  final int current;
  final Set<int> noted;
  final String Function(int page) label;
  final String Function(int page)? preview;

  @override
  State<_PagePicker> createState() => _PagePickerState();
}

class _PagePickerState extends State<_PagePicker> {
  late final Set<int> _chosen = {if (!widget.noted.contains(widget.current)) widget.current};
  final _range = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _range.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _set(Iterable<int> pages) => setState(() {
        _chosen
          ..clear()
          ..addAll(pages);
      });

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chosen = _chosen.toList()..sort();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(strings.notesFromPages, style: theme.textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(strings.pickPagesHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ActionChip(label: Text(strings.thisPage), onPressed: () => _set([widget.current])),
                ActionChip(
                    label: Text(strings.allPages),
                    onPressed: () => _set([for (var p = 1; p <= widget.total; p++) p])),
                ActionChip(label: Text(strings.noPages), onPressed: () => _set(const [])),
                SizedBox(
                  width: 190,
                  child: TextField(
                    controller: _range,
                    keyboardType: TextInputType.text,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: strings.pageRangeHint,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      final pages = parsePageRanges(v, widget.total);
                      if (pages.isNotEmpty) _set(pages);
                    },
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Scrollbar(
                controller: _scroll,
                child: ListView.builder(
                  controller: _scroll,
                  itemCount: widget.total,
                  itemBuilder: (context, i) {
                    final page = i + 1;
                    final preview = widget.preview?.call(page);
                    return CheckboxListTile(
                      value: _chosen.contains(page),
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (on) => setState(() => on == true ? _chosen.add(page) : _chosen.remove(page)),
                      title: Text(
                        widget.label(page) + (page == widget.current ? '  ·  ${strings.thisPage}' : ''),
                        style: page == widget.current ? const TextStyle(fontWeight: FontWeight.w600) : null,
                      ),
                      subtitle: preview == null || preview.isEmpty
                          ? null
                          : Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis),
                      secondary: widget.noted.contains(page)
                          ? Tooltip(
                              message: strings.pageNoted,
                              child: Icon(Icons.check_circle, color: scheme.primary, size: 20),
                            )
                          : null,
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                onPressed: chosen.isEmpty ? null : () => Navigator.pop(context, chosen),
                icon: const Icon(Icons.auto_awesome),
                label: Text(strings.makeNotesFromPages(chosen.length)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExplainSheet extends StatelessWidget {
  const _ExplainSheet({required this.passage, required this.answer, required this.onSave});

  final String passage;
  final Future<String> answer;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(strings.explanation, style: theme.textTheme.titleLarge),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: theme.colorScheme.primary, width: 3)),
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                ),
                child: Text(passage,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
              ),
              const SizedBox(height: 14),
              FutureBuilder<String>(
                future: answer,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return Text('${snap.error}', style: TextStyle(color: theme.colorScheme.error));
                  }
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: CupertinoActivityIndicator(),
                    );
                  }
                  return NoteText(text: snap.data!, selectable: true);
                },
              ),
              const SizedBox(height: 18),
              FilledButton.tonalIcon(
                onPressed: onSave,
                icon: const Icon(Icons.style_outlined),
                label: Text(strings.saveAsNote),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
