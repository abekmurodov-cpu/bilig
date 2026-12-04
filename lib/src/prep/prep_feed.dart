import 'dart:convert';

/// The study-plan feed behind the Prep screen: milestones, an ordered course
/// path, internship applications and the latest weekly summary. It is a
/// plain JSON file (see `docs/prep-feed.md`) that something outside the app
/// keeps up to date — a weekly check-in writes it, Bilig only reads it.
class PrepFeed {
  const PrepFeed({
    required this.updated,
    this.summary,
    this.stats = const {},
    this.milestones = const [],
    this.path = const [],
    this.applications = const [],
    this.trackerUrl,
  });

  /// When the feed was last written; a newer one means a new summary.
  final DateTime updated;
  final PrepSummary? summary;

  /// Counters to show as chips, label → value (e.g. "LeetCode" → "12").
  final Map<String, String> stats;
  final List<PrepItem> milestones;
  final List<PrepItem> path;
  final List<PrepApplication> applications;

  /// Where the full tracker lives, to open from the screen.
  final String? trackerUrl;

  static PrepFeed parse(String source) =>
      fromJson(jsonDecode(source) as Map<String, dynamic>);

  static PrepFeed fromJson(Map<String, dynamic> json) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) read) => [
          for (final e in (json[key] as List? ?? const []))
            if (e is Map) read(e.cast<String, dynamic>()),
        ];
    final summary = json['summary'];
    final stats = json['stats'];
    return PrepFeed(
      updated: DateTime.tryParse('${json['updated']}') ?? DateTime(2000),
      summary: summary is Map
          ? PrepSummary.fromJson(summary.cast<String, dynamic>())
          : null,
      stats: {
        if (stats is Map)
          for (final e in stats.entries)
            if (e.value != null && '${e.value}'.isNotEmpty) '${e.key}': '${e.value}',
      },
      milestones: list('milestones', PrepItem.fromJson),
      path: list('path', PrepItem.fromJson),
      applications: list('applications', PrepApplication.fromJson),
      trackerUrl: _text(json['tracker_url']),
    );
  }

  /// Everything with a date that isn't finished yet, soonest first.
  List<PrepItem> open() => [
        for (final i in [...milestones, ...path])
          if (i.due != null && !i.isDone) i,
      ]..sort((a, b) => a.due!.compareTo(b.due!));

  /// Open items whose day has passed.
  List<PrepItem> overdue({DateTime? now}) {
    final today = _day(now ?? DateTime.now());
    return [for (final i in open()) if (i.due!.isBefore(today)) i];
  }

  /// Open items due today or later, soonest first.
  List<PrepItem> upcoming({DateTime? now}) {
    final today = _day(now ?? DateTime.now());
    return [for (final i in open()) if (!i.due!.isBefore(today)) i];
  }

  int get doneCount =>
      [...milestones, ...path].where((i) => i.isDone).length;
  int get totalCount => milestones.length + path.length;
}

/// The check-in's words for the week.
class PrepSummary {
  const PrepSummary({
    this.weekEnding,
    this.onTrack,
    this.text = '',
    this.priorities = const [],
  });

  final DateTime? weekEnding;

  /// "Ahead", "On track", "Behind" or anything else the check-in says.
  final String? onTrack;
  final String text;
  final List<String> priorities;

  factory PrepSummary.fromJson(Map<String, dynamic> json) => PrepSummary(
        weekEnding: _date(json['week_ending']),
        onTrack: _text(json['on_track']),
        text: _text(json['text']) ?? '',
        priorities: [
          for (final p in (json['priorities'] as List? ?? const []))
            if ('$p'.trim().isNotEmpty) '$p'.trim(),
        ],
      );

  PrepPace get pace => PrepPace.of(onTrack);
}

/// How the week went, for colouring.
enum PrepPace {
  ahead,
  onTrack,
  behind,
  unknown;

  static PrepPace of(String? word) {
    final w = (word ?? '').toLowerCase();
    if (w.contains('ahead')) return ahead;
    if (w.contains('behind') || w.contains('late')) return behind;
    if (w.contains('track')) return onTrack;
    return unknown;
  }
}

/// A milestone or a step of the course path.
class PrepItem {
  const PrepItem({
    required this.title,
    this.due,
    this.area,
    this.status = 'Not started',
    this.notes,
  });

  final String title;
  final DateTime? due;

  /// A group: "AWS", "Career", or a path's phase.
  final String? area;
  final String status;
  final String? notes;

  bool get isDone => status.toLowerCase() == 'done';
  bool get isStarted => status.toLowerCase() == 'in progress';

  factory PrepItem.fromJson(Map<String, dynamic> json) => PrepItem(
        title: _text(json['title']) ?? '',
        due: _date(json['due']),
        area: _text(json['area']) ?? _text(json['phase']),
        status: _text(json['status']) ?? 'Not started',
        notes: _text(json['notes']),
      );

  /// Whole days from [now] to the due day (negative once past).
  int? daysLeft({DateTime? now}) =>
      due?.difference(_day(now ?? DateTime.now())).inDays;
}

class PrepApplication {
  const PrepApplication({
    required this.company,
    this.role,
    this.deadline,
    this.status,
    this.nextStep,
    this.link,
  });

  final String company;
  final String? role;
  final DateTime? deadline;
  final String? status;
  final String? nextStep;
  final String? link;

  factory PrepApplication.fromJson(Map<String, dynamic> json) => PrepApplication(
        company: _text(json['company']) ?? '',
        role: _text(json['role']),
        deadline: _date(json['deadline']),
        status: _text(json['status']),
        nextStep: _text(json['next_step']),
        link: _text(json['link']),
      );

  /// Still waiting to be sent, with a date to beat.
  bool get isPending =>
      deadline != null && (status == null || status!.toLowerCase() == 'to apply');
}

/// When each deadline reminder fires and what it is about: three days
/// before, the evening before and the morning of each open item (pending
/// applications too), skipping times already past. Soonest first, at most
/// [limit] of them.
List<(DateTime, PrepItem)> prepReminderTimes(PrepFeed feed,
    {DateTime? now, int limit = 30}) {
  final at = now ?? DateTime.now();
  final items = [
    ...feed.open(),
    for (final a in feed.applications)
      if (a.isPending)
        PrepItem(
            title: a.role == null ? a.company : '${a.company} — ${a.role}',
            due: a.deadline,
            area: 'Application'),
  ];
  final plan = <(DateTime, PrepItem)>[];
  for (final item in items) {
    final d = item.due!;
    for (final remindAt in [
      DateTime(d.year, d.month, d.day - 3, 19),
      DateTime(d.year, d.month, d.day - 1, 19),
      DateTime(d.year, d.month, d.day, 9),
    ]) {
      if (remindAt.isAfter(at)) plan.add((remindAt, item));
    }
  }
  plan.sort((a, b) => a.$1.compareTo(b.$1));
  return plan.take(limit).toList();
}

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

DateTime? _date(Object? value) {
  final parsed = value == null ? null : DateTime.tryParse('$value');
  return parsed == null ? null : _day(parsed);
}

String? _text(Object? value) {
  final s = value?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}
