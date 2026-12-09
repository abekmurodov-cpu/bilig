import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../llm/llm_provider.dart';
import '../llm/llm_providers.dart';
import '../models/knowledge_item.dart';
import '../providers/knowledge_providers.dart';
import 'course_material.dart';
import 'material_store.dart';

const _uuid = Uuid();

/// Where materials are kept; opened on first use. Tests override it.
final materialStoreProvider = FutureProvider<MaterialStore>((ref) => HiveMaterialStore.open());

/// Every course material, newest first.
class MaterialsNotifier extends AsyncNotifier<List<CourseMaterial>> {
  Future<MaterialStore> get _store => ref.read(materialStoreProvider.future);

  @override
  Future<List<CourseMaterial>> build() async {
    final all = await (await ref.watch(materialStoreProvider.future)).getAll();
    return all..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  }

  List<CourseMaterial> get _list => state.asData?.value ?? const [];

  /// Adds a file to [category]. Returns the new material.
  Future<CourseMaterial> add(String category, String name, Uint8List bytes) async {
    final store = await _store;
    final material = CourseMaterial(
      id: _uuid.v4(),
      category: category,
      name: name.trim().isEmpty ? 'Material' : name.trim(),
      addedAt: DateTime.now(),
      size: bytes.length,
    );
    await store.putFile(material.id, material.extension, bytes);
    await store.save(material);
    state = AsyncData([material, ..._list]);
    return material;
  }

  /// Saves a changed material (position, highlights, name).
  Future<void> put(CourseMaterial material) async {
    await (await _store).save(material);
    state = AsyncData([
      for (final m in _list) m.id == material.id ? material : m,
    ]);
  }

  Future<void> remove(CourseMaterial material) async {
    await (await _store).delete(material);
    state = AsyncData([for (final m in _list) if (m.id != material.id) m]);
  }

  /// Moves a course's materials along when the course is renamed.
  Future<void> renameCategory(String from, String to) async {
    for (final m in _list.where((m) => m.category == from)) {
      await put(m.copyWith(category: to));
    }
  }

  Future<Uint8List?> bytesOf(CourseMaterial material) async => (await _store).readFile(material);

  Future<String?> pathOf(CourseMaterial material) async => (await _store).pathOf(material);

  CourseMaterial? byId(String id) {
    for (final m in _list) {
      if (m.id == id) return m;
    }
    return null;
  }
}

final materialsProvider =
    AsyncNotifierProvider<MaterialsNotifier, List<CourseMaterial>>(MaterialsNotifier.new);

/// One course's materials.
final courseMaterialsProvider = Provider.family<List<CourseMaterial>, String>((ref, category) => [
      for (final m in ref.watch(materialsProvider).asData?.value ?? const <CourseMaterial>[])
        if (m.category == category) m,
    ]);

/// Turns what a student reads into notes in the material's course.
class ReadingAssistant {
  ReadingAssistant(this.ref, this.material);

  /// The app's providers (from `ProviderScope.containerOf`).
  final ProviderContainer ref;
  final CourseMaterial material;

  LlmProvider? get llm => ref.read(llmProvider);

  /// Notes in the course already, by lower-cased prompt, to skip repeats.
  Set<String> _existingFronts() => {
        for (final n in ref.read(knowledgeListProvider).asData?.value ?? const <KnowledgeItem>[])
          if (n.category == material.category) n.front.trim().toLowerCase(),
      };

  /// Saves [drafts] to the course, tagged with the material's title, leaving
  /// out ones the course already has. Returns the new notes' ids.
  Future<List<String>> save(List<NoteDraft> drafts, {int? page}) async {
    final seen = _existingFronts();
    final fresh = [
      for (final d in drafts)
        if (d.front.trim().isNotEmpty && seen.add(d.front.trim().toLowerCase()))
          NoteDraft(
            front: d.front,
            back: d.back,
            type: d.type,
            highlights: d.highlights,
            tags: {...d.tags, materialTag(material)}.toList(),
          ),
    ];
    if (fresh.isEmpty) return const [];
    return ref.read(knowledgeListProvider.notifier).addDrafts(fresh, category: material.category);
  }

  /// Notes about a marked [passage] (with its page as [context]). Without an
  /// AI the passage itself is kept as one note to finish later.
  Future<List<String>> notesFrom(String passage, {String? context, int? page}) async {
    final text = passage.trim();
    if (text.isEmpty) return const [];
    final ai = llm;
    if (ai == null) {
      return save([NoteDraft(front: _clip(text, 300), type: KnowledgeType.fact)], page: page);
    }
    final drafts = await ai.notesFromPassage(text, context: context);
    return save(drafts, page: page);
  }

  Future<String> explain(String passage, {String? context}) {
    final ai = llm;
    if (ai == null) throw const LlmException(LlmErrorKind.other, 'Connect an AI in Settings first');
    return ai.explainPassage(passage.trim(), context: context);
  }

  /// Notes from a whole page of reading.
  Future<List<String>> notesFromPage(String text, {required int page}) async {
    final ai = llm;
    if (ai == null) return const [];
    final drafts = await ai.notesFromText(text);
    return save(drafts, page: page);
  }

  Future<void> undo(List<String> ids) async {
    final notes = ref.read(knowledgeListProvider.notifier);
    for (final id in ids) {
      await notes.delete(id);
    }
  }
}

/// The tag notes made from [material] carry, so they can be found by it.
String materialTag(CourseMaterial material) => _clip(material.title, 40);

String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max).trimRight()}…';

/// Where a page is in [PageNoter].
enum PageNoteStatus { queued, working, done, failed }

@immutable
class PageNoteState {
  const PageNoteState(this.status, {this.count = 0});

  final PageNoteStatus status;

  /// Notes made, once done.
  final int count;
}

/// Makes notes from pages the student asks for, one page at a time, in the
/// order asked. Each page's state is in [states] for its button to show.
class PageNoter {
  PageNoter({required this.make, required this.onDone, required this.onError});

  /// Makes a page's notes; returns their ids.
  final Future<List<String>> Function(int page) make;
  final void Function(int page, List<String> ids) onDone;
  final void Function(int page, Object error) onError;

  final states = ValueNotifier<Map<int, PageNoteState>>(const {});
  final List<int> _queue = [];
  bool _busy = false;
  bool _disposed = false;

  bool isPending(int page) {
    final s = states.value[page]?.status;
    return s == PageNoteStatus.queued || s == PageNoteStatus.working;
  }

  /// Queues [page]; a page already waiting or being read is left alone.
  void request(int page) {
    if (_disposed || isPending(page)) return;
    _queue.add(page);
    _set(page, const PageNoteState(PageNoteStatus.queued));
    _pump();
  }

  Future<void> _pump() async {
    if (_busy || _queue.isEmpty || _disposed) return;
    _busy = true;
    final page = _queue.removeAt(0);
    _set(page, const PageNoteState(PageNoteStatus.working));
    try {
      final ids = await make(page);
      _set(page, PageNoteState(PageNoteStatus.done, count: ids.length));
      if (!_disposed) onDone(page, ids);
    } catch (e) {
      _set(page, const PageNoteState(PageNoteStatus.failed));
      if (!_disposed) onError(page, e);
    } finally {
      _busy = false;
    }
    await _pump();
  }

  void _set(int page, PageNoteState state) {
    if (_disposed) return;
    states.value = {...states.value, page: state};
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
    states.dispose();
  }
}
