import 'dart:convert';

/// What kind of file a material is, which decides how it is shown.
enum MaterialKind {
  pdf,

  /// Word, PowerPoint, Excel and OpenDocument files, read into text.
  office,

  /// Plain text, Markdown and CSV.
  text,
  image,

  /// Kept, but opened in another app (old .doc / .xls / .ppt and others).
  other;

  static MaterialKind fromName(String name) {
    final ext = extensionOf(name);
    return switch (ext) {
      'pdf' => MaterialKind.pdf,
      'docx' || 'pptx' || 'xlsx' || 'odt' || 'odp' || 'ods' => MaterialKind.office,
      'txt' || 'md' || 'markdown' || 'csv' || 'tsv' => MaterialKind.text,
      'png' || 'jpg' || 'jpeg' || 'webp' || 'gif' || 'heic' => MaterialKind.image,
      _ => MaterialKind.other,
    };
  }
}

/// The lower-case extension of [name] without the dot ("" when none).
String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Every extension Bilig can open itself.
const readableExtensions = [
  'pdf', 'docx', 'pptx', 'xlsx', 'odt', 'odp', 'ods', 'txt', 'md', 'markdown', 'csv', 'tsv',
  'png', 'jpg', 'jpeg', 'webp', 'gif',
];

/// Extensions accepted when adding materials: the readable ones, plus old
/// Office formats that are kept and opened in another app.
const acceptedExtensions = [...readableExtensions, 'doc', 'xls', 'ppt', 'rtf', 'epub'];

/// A marked passage in a material. In a PDF, [start]–[end] index the page's
/// text; elsewhere [page] and [block] place it and [text] is found again in
/// that block.
class MaterialHighlight {
  const MaterialHighlight({
    required this.id,
    required this.page,
    required this.text,
    this.block,
    this.start,
    this.end,
    this.noteMade = false,
    required this.createdAt,
  });

  final String id;

  /// 1-based page (PDF page, slide, sheet, or reading section).
  final int page;
  final int? block;
  final int? start;
  final int? end;
  final String text;

  /// A note was made from this passage (drawn in another colour).
  final bool noteMade;
  final DateTime createdAt;

  MaterialHighlight copyWith({bool? noteMade}) => MaterialHighlight(
        id: id,
        page: page,
        block: block,
        start: start,
        end: end,
        text: text,
        noteMade: noteMade ?? this.noteMade,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'page': page,
        if (block != null) 'block': block,
        if (start != null) 'start': start,
        if (end != null) 'end': end,
        'text': text,
        if (noteMade) 'note': true,
        'at': createdAt.toIso8601String(),
      };

  static MaterialHighlight? fromMap(Object? m) {
    if (m is! Map || m['id'] is! String || m['text'] is! String) return null;
    return MaterialHighlight(
      id: m['id'] as String,
      page: (m['page'] as num?)?.toInt() ?? 1,
      block: (m['block'] as num?)?.toInt(),
      start: (m['start'] as num?)?.toInt(),
      end: (m['end'] as num?)?.toInt(),
      text: m['text'] as String,
      noteMade: m['note'] == true,
      createdAt: DateTime.tryParse('${m['at']}') ?? DateTime.now(),
    );
  }
}

/// A lecture file attached to a course (a category).
class CourseMaterial {
  const CourseMaterial({
    required this.id,
    required this.category,
    required this.name,
    required this.addedAt,
    this.size = 0,
    this.lastPage = 1,
    this.pageCount,
    this.highlights = const [],
    this.notedPages = const {},
    this.openedAt,
  });

  final String id;
  final String category;

  /// The file's name as added ("Lecture 3.pdf"); its extension picks [kind].
  final String name;
  final DateTime addedAt;
  final int size;

  /// Where the reader was, to open there again.
  final int lastPage;
  final int? pageCount;
  final List<MaterialHighlight> highlights;

  /// Pages auto-notes already turned into notes.
  final Set<int> notedPages;
  final DateTime? openedAt;

  MaterialKind get kind => MaterialKind.fromName(name);
  String get extension => extensionOf(name);

  /// The name without its extension, used as the notes' tag.
  String get title {
    final dot = name.lastIndexOf('.');
    return (dot > 0 ? name.substring(0, dot) : name).trim();
  }

  CourseMaterial copyWith({
    String? category,
    String? name,
    int? lastPage,
    int? pageCount,
    List<MaterialHighlight>? highlights,
    Set<int>? notedPages,
    DateTime? openedAt,
  }) =>
      CourseMaterial(
        id: id,
        category: category ?? this.category,
        name: name ?? this.name,
        addedAt: addedAt,
        size: size,
        lastPage: lastPage ?? this.lastPage,
        pageCount: pageCount ?? this.pageCount,
        highlights: highlights ?? this.highlights,
        notedPages: notedPages ?? this.notedPages,
        openedAt: openedAt ?? this.openedAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'category': category,
        'name': name,
        'added': addedAt.toIso8601String(),
        'size': size,
        'last': lastPage,
        if (pageCount != null) 'pages': pageCount,
        'highlights': [for (final h in highlights) h.toMap()],
        'noted': notedPages.toList()..sort(),
        if (openedAt != null) 'opened': openedAt!.toIso8601String(),
      };

  String toJson() => jsonEncode(toMap());

  static CourseMaterial? fromJson(String json) {
    try {
      final m = jsonDecode(json);
      if (m is! Map || m['id'] is! String || m['name'] is! String) return null;
      return CourseMaterial(
        id: m['id'] as String,
        category: '${m['category'] ?? ''}',
        name: m['name'] as String,
        addedAt: DateTime.tryParse('${m['added']}') ?? DateTime.now(),
        size: (m['size'] as num?)?.toInt() ?? 0,
        lastPage: (m['last'] as num?)?.toInt() ?? 1,
        pageCount: (m['pages'] as num?)?.toInt(),
        highlights: [
          for (final h in (m['highlights'] as List?) ?? const [])
            ?MaterialHighlight.fromMap(h),
        ],
        notedPages: {for (final p in (m['noted'] as List?) ?? const []) (p as num).toInt()},
        openedAt: DateTime.tryParse('${m['opened']}'),
      );
    } catch (_) {
      return null;
    }
  }
}
