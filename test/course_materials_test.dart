import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:knowledge/src/data/image_store.dart';
import 'package:knowledge/src/data/settings_repository.dart';
import 'package:knowledge/src/llm/llm_providers.dart';
import 'package:knowledge/src/materials/course_material.dart';
import 'package:knowledge/src/materials/doc_extract.dart';
import 'package:knowledge/src/materials/material_providers.dart';
import 'package:knowledge/src/materials/material_store.dart';
import 'package:knowledge/src/providers/knowledge_providers.dart';
import 'package:knowledge/src/providers/settings_providers.dart';

import 'key_ideas_test.dart' show CannedLlm, note;
import 'widget_test.dart' show FakeRepository;

Uint8List zip(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, content) => archive.addFile(ArchiveFile.string(name, content)));
  return ZipEncoder().encodeBytes(archive);
}

const _w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
const _a = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

void main() {
  group('reading documents', () {
    test('Word: headings, lists, paragraphs and tables', () {
      final bytes = zip({
        'word/document.xml': '<w:document $_w><w:body>'
            '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Cell biology</w:t></w:r></w:p>'
            '<w:p><w:r><w:t xml:space="preserve">The cell is the </w:t></w:r><w:r><w:t>unit of life.</w:t></w:r></w:p>'
            '<w:p><w:pPr><w:numPr><w:ilvl w:val="1"/></w:numPr></w:pPr><w:r><w:t>Nucleus</w:t></w:r></w:p>'
            '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Organelle</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Job</w:t></w:r></w:p></w:tc></w:tr>'
            '<w:tr><w:tc><w:p><w:r><w:t>Ribosome</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Makes proteins</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
            '</w:body></w:document>',
      });
      final doc = extractDocument(bytes, 'docx');
      final blocks = doc.pages.single.blocks;
      expect(blocks.map((b) => b.kind), [
        DocBlockKind.heading, DocBlockKind.paragraph, DocBlockKind.bullet, DocBlockKind.row, DocBlockKind.row,
      ]);
      expect(blocks[0].level, 1);
      expect(blocks[1].text, 'The cell is the unit of life.');
      expect(blocks[2].level, 1);
      expect(blocks[4].cells, ['Ribosome', 'Makes proteins']);
      expect(doc.pages.single.text, contains('Ribosome | Makes proteins'));
    });

    test('PowerPoint: slides in the presentation’s order, titles and bullets', () {
      String slide(String title, String bullet) => '<p:sld $_a><p:cSld><p:spTree>'
          '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
          '<p:txBody><a:p><a:r><a:t>$title</a:t></a:r></a:p></p:txBody></p:sp>'
          '<p:sp><p:txBody><a:p><a:pPr lvl="1"/><a:r><a:t>$bullet</a:t></a:r></a:p></p:txBody></p:sp>'
          '</p:spTree></p:cSld></p:sld>';
      final bytes = zip({
        'ppt/presentation.xml': '<p:presentation $_a><p:sldIdLst>'
            '<p:sldId id="256" r:id="rId3"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst></p:presentation>',
        'ppt/_rels/presentation.xml.rels':
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId2" Target="slides/slide1.xml"/>'
                '<Relationship Id="rId3" Target="slides/slide2.xml"/></Relationships>',
        'ppt/slides/slide1.xml': slide('Second', 'Mitosis'),
        'ppt/slides/slide2.xml': slide('First', 'Meiosis'),
      });
      final doc = extractDocument(bytes, 'pptx');
      expect(doc.pages.map((p) => p.title), ['First', 'Second']);
      expect(doc.pages.first.blocks.single.kind, DocBlockKind.bullet);
      expect(doc.pages.first.blocks.single.level, 1);
      expect(doc.pages.first.text, 'First\nMeiosis');
    });

    test('Excel: shared strings, numbers and gaps in a sheet', () {
      final bytes = zip({
        'xl/workbook.xml': '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            '<sheets><sheet name="Grades" sheetId="1" r:id="rId1"/></sheets></workbook>',
        'xl/_rels/workbook.xml.rels':
            '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
        'xl/sharedStrings.xml': '<sst><si><t>Name</t></si><si><t>Score</t></si><si><r><t>Ali</t></r></si></sst>',
        'xl/worksheets/sheet1.xml': '<worksheet><sheetData>'
            '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>'
            '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="C2"><v>0.30000000000000004</v></c></row>'
            '</sheetData></worksheet>',
      });
      final page = extractDocument(bytes, 'xlsx').pages.single;
      expect(page.title, 'Grades');
      expect(page.blocks.map((b) => b.cells), [
        ['Name', '', 'Score'],
        ['Ali', '', '0.3'],
      ]);
    });

    test('OpenDocument: spaces kept as elements, lists and tables', () {
      final bytes = zip({
        'content.xml': '<office:document-content '
            'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
            'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
            'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0">'
            '<office:body><office:text>'
            '<text:h text:outline-level="2">Light</text:h>'
            '<text:p>Plants turn <text:span>light</text:span><text:span><text:s/>into energy.</text:span></text:p>'
            '<text:list><text:list-item><text:p>Chlorophyll</text:p></text:list-item></text:list>'
            '<table:table><table:table-row><table:table-cell><text:p>Stage</text:p></table:table-cell>'
            '<table:table-cell><text:p>Place</text:p></table:table-cell></table:table-row></table:table>'
            '</office:text></office:body></office:document-content>',
      });
      final blocks = extractDocument(bytes, 'odt').pages.single.blocks;
      expect(blocks.map((b) => b.plain), ['Light', 'Plants turn light into energy.', 'Chlorophyll', 'Stage | Place']);
      expect(blocks.map((b) => b.kind),
          [DocBlockKind.heading, DocBlockKind.paragraph, DocBlockKind.bullet, DocBlockKind.row]);
    });

    test('typed bullets become list items', () {
      expect(typedBullet('•\tOxygen is released')?.text, 'Oxygen is released');
      expect(typedBullet('- item')?.kind, DocBlockKind.bullet);
      expect(typedBullet('-5 degrees'), isNull);
    });

    test('CSV keeps quoted commas and quotes', () {
      expect(parseDelimited('a,"b, c","say ""hi"""\n1,2,3', ','), [
        ['a', 'b, c', 'say "hi"'],
        ['1', '2', '3'],
      ]);
    });

    test('long text is split into parts at top headings', () {
      final text = '# One\n${'word ' * 300}\n\n# Two\n${'more ' * 300}';
      final doc = extractDocument(Uint8List.fromList(utf8.encode(text)), 'md');
      expect(doc.pages.length, 2);
      expect(doc.pages[1].blocks.first.text, 'Two');
    });

    test('a broken file says so', () {
      expect(() => extractDocument(Uint8List.fromList([1, 2, 3]), 'docx'),
          throwsA(isA<DocReadException>()));
    });
  });

  test('a material keeps its highlights and progress through saving', () {
    final m = CourseMaterial(
      id: 'm1',
      category: 'Biology',
      name: 'Lecture 3.pdf',
      addedAt: DateTime(2026, 12, 1),
      lastPage: 4,
      pageCount: 20,
      highlights: [
        MaterialHighlight(id: 'h', page: 4, start: 10, end: 30, text: 'ATP synthase', noteMade: true, createdAt: DateTime(2026, 12, 2)),
      ],
      notedPages: const {1, 2},
    );
    final back = CourseMaterial.fromJson(m.toJson())!;
    expect(back.kind, MaterialKind.pdf);
    expect(back.title, 'Lecture 3');
    expect(back.lastPage, 4);
    expect(back.highlights.single.text, 'ATP synthase');
    expect(back.highlights.single.noteMade, isTrue);
    expect(back.highlights.single.end, 30);
    expect(back.notedPages, {1, 2});
    expect(MaterialKind.fromName('slides.PPTX'), MaterialKind.office);
    expect(MaterialKind.fromName('old.doc'), MaterialKind.other);
  });

  group('notes from a page', () {
    test('pages are taken one at a time, in the order tapped', () async {
      final started = <int>[];
      final gates = <int, Completer<List<String>>>{};
      final done = <int, List<String>>{};
      final noter = PageNoter(
        make: (page) {
          started.add(page);
          return (gates[page] = Completer()).future;
        },
        onDone: (page, ids) => done[page] = ids,
        onError: (_, _) {},
      );
      noter.request(3);
      noter.request(1);
      noter.request(3); // already waiting: ignored
      await Future<void>.delayed(Duration.zero);
      expect(started, [3]);
      expect(noter.states.value[3]!.status, PageNoteStatus.working);
      expect(noter.states.value[1]!.status, PageNoteStatus.queued);

      gates[3]!.complete(['a', 'b']);
      await Future<void>.delayed(Duration.zero);
      expect(done[3], ['a', 'b']);
      expect(noter.states.value[3]!.count, 2);
      expect(started, [3, 1]);

      gates[1]!.complete(const []);
      await Future<void>.delayed(Duration.zero);
      expect(noter.states.value[1]!.status, PageNoteStatus.done);
      noter.dispose();
    });

    test('a failed page says so and the next one still runs', () async {
      final errors = <int>[];
      final noter = PageNoter(
        make: (page) async => page == 1 ? throw Exception('no key') : ['x'],
        onDone: (_, _) {},
        onError: (page, _) => errors.add(page),
      );
      noter.request(1);
      noter.request(2);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(errors, [1]);
      expect(noter.states.value[1]!.status, PageNoteStatus.failed);
      expect(noter.states.value[2]!.status, PageNoteStatus.done);
      noter.dispose();
    });
  });

  group('notes from reading', () {
    late ProviderContainer container;
    late FakeRepository repo;
    late ImageStore images;

    setUpAll(() async {
      Hive.init(Directory.systemTemp.createTempSync().path);
      images = ImageStore(await Hive.openBox<String>('materials_img_test'));
    });
    final material = CourseMaterial(
        id: 'm', category: 'Biology', name: 'Cells lecture.pdf', addedAt: DateTime(2026, 12, 1));

    ProviderContainer make(String? reply) => ProviderContainer(overrides: [
          knowledgeRepositoryProvider.overrideWithValue(repo),
          imageStoreProvider.overrideWithValue(images),
          settingsRepositoryProvider.overrideWithValue(SettingsRepository.memory()),
          materialStoreProvider.overrideWith((ref) async => MemoryMaterialStore()),
          llmProvider.overrideWithValue(reply == null ? null : CannedLlm(reply)),
        ]);

    setUp(() async {
      repo = FakeRepository();
      await repo.save(note('old', 'What is ATP?', category: 'Biology'));
    });

    tearDown(() => container.dispose());

    test('a marked passage becomes tagged notes in the course, skipping repeats', () async {
      container = make(jsonEncode({
        'notes': [
          {'front': 'What is ATP?', 'back': 'The cell’s energy currency.'},
          {'front': 'Where is ATP made?', 'back': 'In the mitochondria.', 'highlights': ['mitochondria', 'nowhere']},
        ],
      }));
      await container.read(knowledgeListProvider.future);
      final ids = await ReadingAssistant(container, material)
          .notesFrom('ATP is made in the mitochondria.', context: 'page text');
      expect(ids, hasLength(1));
      final notes = container.read(knowledgeListProvider).value!;
      final made = notes.firstWhere((n) => n.id == ids.single);
      expect(made.front, 'Where is ATP made?');
      expect(made.category, 'Biology');
      expect(made.tags, ['Cells lecture']);
      expect(made.highlights, ['mitochondria']);

      await ReadingAssistant(container, material).undo(ids);
      expect(container.read(knowledgeListProvider).value!.any((n) => n.id == ids.single), isFalse);
    });

    test('without an AI the passage itself is kept as a note', () async {
      container = make(null);
      await container.read(knowledgeListProvider.future);
      final ids = await ReadingAssistant(container, material).notesFrom('  Ribosomes make proteins.  ');
      final made = container.read(knowledgeListProvider).value!.firstWhere((n) => n.id == ids.single);
      expect(made.front, 'Ribosomes make proteins.');
      expect(made.back, isNull);
    });

    test('materials follow their course when it is renamed', () async {
      container = make(null);
      final notifier = container.read(materialsProvider.notifier);
      await container.read(materialsProvider.future);
      final m = await notifier.add('Biology', 'Week 1.docx', Uint8List.fromList([1, 2]));
      await notifier.renameCategory('Biology', 'Bio 101');
      expect(container.read(courseMaterialsProvider('Bio 101')).single.id, m.id);
      expect(container.read(courseMaterialsProvider('Biology')), isEmpty);
      expect(await notifier.bytesOf(m), [1, 2]);
    });
  });
}
