import 'dart:async';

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

/// What auto-notes is doing.
@immutable
class AutoNotesStatus {
  const AutoNotesStatus({this.working = false, this.made = 0, this.error, this.pending});

  final bool working;

  /// Notes made in this reading session.
  final int made;
  final String? error;

  /// The page waiting for the reader to stay on it.
  final int? pending;
}

/// Makes notes from each page the reader stays on for [dwell], once per page,
/// one page at a time. Pages need some text to be worth a request.
class AutoNoter {
  AutoNoter({
    required this.notesFromPage,
    required this.onPageNoted,
    this.dwell = const Duration(seconds: 15),
    this.minChars = 120,
    Set<int> noted = const {},
  }) : _noted = {...noted};

  final Future<List<String>> Function(String text, int page) notesFromPage;
  final void Function(int page) onPageNoted;
  final Duration dwell;
  final int minChars;
  final Set<int> _noted;

  final status = ValueNotifier(const AutoNotesStatus());
  Timer? _timer;
  bool _enabled = false;
  bool _busy = false;
  bool _disposed = false;
  final List<(int, String)> _queue = [];

  bool get enabled => _enabled;
  bool isNoted(int page) => _noted.contains(page);

  set enabled(bool on) {
    _enabled = on;
    if (!on) {
      _timer?.cancel();
      _queue.clear();
      _set(pending: null);
    }
  }

  /// The reader is now on [page], whose text is [text].
  void visit(int page, String text) {
    _timer?.cancel();
    if (!_enabled || _noted.contains(page) || text.trim().length < minChars) {
      _set(pending: null);
      return;
    }
    _set(pending: page);
    _timer = Timer(dwell, () {
      if (_queue.every((q) => q.$1 != page)) _queue.add((page, text));
      _set(pending: null);
      _pump();
    });
  }

  Future<void> _pump() async {
    if (_busy || _queue.isEmpty || !_enabled) return;
    _busy = true;
    final (page, text) = _queue.removeAt(0);
    _set(working: true, error: null);
    try {
      final ids = await notesFromPage(text, page);
      _noted.add(page);
      if (!_disposed) onPageNoted(page);
      _set(working: false, made: status.value.made + ids.length);
    } catch (e) {
      _set(working: false, error: '$e');
    } finally {
      _busy = false;
    }
    unawaited(_pump());
  }

  void _set({bool? working, int? made, Object? error = _keep, Object? pending = _keep}) {
    if (_disposed) return;
    final s = status.value;
    status.value = AutoNotesStatus(
      working: working ?? s.working,
      made: made ?? s.made,
      error: identical(error, _keep) ? s.error : error as String?,
      pending: identical(pending, _keep) ? s.pending : pending as int?,
    );
  }

  void dispose() {
    _timer?.cancel();
    _enabled = false;
    _disposed = true;
    status.dispose();
  }
}

const Object _keep = Object();
