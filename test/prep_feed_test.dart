import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:knowledge/src/data/settings_repository.dart';
import 'package:knowledge/src/l10n/app_strings.dart';
import 'package:knowledge/src/notifications/notification_providers.dart';
import 'package:knowledge/src/notifications/notification_service.dart';
import 'package:knowledge/src/prep/prep_feed.dart';
import 'package:knowledge/src/prep/prep_providers.dart';
import 'package:knowledge/src/providers/settings_providers.dart';

Map<String, dynamic> sample({String updated = '2026-12-06T19:55:00+05:00'}) => {
      'version': 1,
      'updated': updated,
      'tracker_url': 'https://example.com/tracker',
      'summary': {
        'week_ending': '2026-12-06',
        'on_track': 'On track',
        'text': 'Good start.',
        'priorities': ['Finish Cloud Practitioner Essentials', ' ', 'Send 5 applications'],
      },
      'stats': {'LeetCode': 12, 'StrataScratch': null, 'Hours': '9'},
      'milestones': [
        {'title': 'CV v1', 'due': '2026-12-15', 'area': 'Career', 'status': 'Done'},
        {'title': 'Applications', 'due': '2026-12-31', 'area': 'Career', 'status': 'In progress'},
        {'title': 'Old one', 'due': '2026-12-01', 'area': 'SQL', 'status': 'Not started'},
      ],
      'path': [
        {'phase': '1. Basics', 'title': 'Cloud Practitioner Essentials', 'due': '2026-12-10', 'status': 'Not started'},
        {'phase': '2. Core', 'title': 'No date', 'status': 'Not started'},
      ],
      'applications': [
        {'company': 'Acme', 'role': 'Data intern', 'deadline': '2026-12-20', 'status': 'To apply'},
        {'company': 'Beta', 'deadline': '2026-12-12', 'status': 'Applied'},
      ],
    };

void main() {
  final now = DateTime(2026, 12, 7, 10);

  test('reads the feed', () {
    final feed = PrepFeed.parse(jsonEncode(sample()));
    expect(feed.summary!.pace, PrepPace.onTrack);
    expect(feed.summary!.priorities, ['Finish Cloud Practitioner Essentials', 'Send 5 applications']);
    expect(feed.stats, {'LeetCode': '12', 'Hours': '9'});
    expect(feed.path.first.area, '1. Basics');
    expect(feed.trackerUrl, 'https://example.com/tracker');
    expect(feed.doneCount, 1);
    expect(feed.totalCount, 5);
  });

  test('a sparse feed still reads', () {
    final feed = PrepFeed.parse('{"updated": "nonsense"}');
    expect(feed.summary, isNull);
    expect(feed.milestones, isEmpty);
    expect(feed.upcoming(now: now), isEmpty);
  });

  test('overdue and upcoming leave out done and undated items', () {
    final feed = PrepFeed.parse(jsonEncode(sample()));
    expect([for (final i in feed.overdue(now: now)) i.title], ['Old one']);
    expect([for (final i in feed.upcoming(now: now)) i.title],
        ['Cloud Practitioner Essentials', 'Applications']);
    expect(feed.upcoming(now: now).first.daysLeft(now: now), 3);
  });

  test('reminders: 3 days before, the evening before, the morning of', () {
    final feed = PrepFeed.parse(jsonEncode(sample()));
    final plan = prepReminderTimes(feed, now: now);
    final essentials = [
      for (final (at, item) in plan)
        if (item.title == 'Cloud Practitioner Essentials') at,
    ];
    expect(essentials, [
      DateTime(2026, 12, 7, 19),
      DateTime(2026, 12, 9, 19),
      DateTime(2026, 12, 10, 9),
    ]);
    // A pending application reminds too; one already sent does not.
    expect(plan.any((p) => p.$2.title == 'Acme — Data intern'), isTrue);
    expect(plan.any((p) => p.$2.title.startsWith('Beta')), isFalse);
    // Soonest first, and capped.
    expect(plan.first.$1, DateTime(2026, 12, 7, 19));
    expect(prepReminderTimes(feed, now: now, limit: 2), hasLength(2));
  });

  test('due wording in every language', () {
    const en = AppStrings(AppLanguage.en);
    const ru = AppStrings(AppLanguage.ru);
    expect(en.prepDue(0), 'Due today');
    expect(en.prepDue(1), 'Due tomorrow');
    expect(en.prepDue(5), 'In 5 days');
    expect(en.prepDue(-1), '1 day late');
    expect(ru.prepDue(2), 'Через 2 дня');
    expect(ru.prepDue(5), 'Через 5 дней');
    for (final l in AppLanguage.values) {
      expect(AppStrings(l).prepStatus('Done'), isNotEmpty);
      expect(AppStrings(l).prepStatus('Something else'), 'Something else');
    }
  });

  group('PrepNotifier', () {
    late _FakeNotifications notifications;
    late SettingsRepository settings;
    late String body;

    ProviderContainer container() => ProviderContainer(overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          notificationServiceProvider.overrideWithValue(notifications),
          prepFetchProvider.overrideWithValue((_) async => body),
        ]);

    setUp(() {
      notifications = _FakeNotifications();
      settings = SettingsRepository.memory();
      body = jsonEncode(sample());
    });

    test('is off until an address is set', () async {
      final c = container();
      addTearDown(c.dispose);
      expect(c.read(prepProvider).enabled, isFalse);
      await c.read(prepProvider.notifier).refresh();
      expect(c.read(prepProvider).feed, isNull);
    });

    test('reads, keeps a copy, and announces only newer summaries', () async {
      final c = container();
      addTearDown(c.dispose);
      final prep = c.read(prepProvider.notifier);
      await prep.setReminders(true);
      await prep.setUrl('https://example.com/tracker.json');
      expect(c.read(prepProvider).feed!.summary!.text, 'Good start.');
      expect(settings.getString(SettingsRepository.kPrepFeedCache), body);
      expect(notifications.scheduled, isNotEmpty);
      // The first read sets the baseline without a banner.
      expect(notifications.shown, isEmpty);

      await prep.refresh();
      expect(notifications.shown, isEmpty);

      body = jsonEncode(sample(updated: '2026-12-13T19:55:00+05:00'));
      await prep.refresh();
      expect(notifications.shown, hasLength(1));
    });

    test('a failed read keeps the last copy and says why', () async {
      final c = container();
      addTearDown(c.dispose);
      final prep = c.read(prepProvider.notifier);
      await prep.setUrl('https://example.com/tracker.json');
      body = 'not json';
      await prep.refresh();
      expect(c.read(prepProvider).feed, isNotNull);
      expect(c.read(prepProvider).error, isNotNull);
    });

    test('clearing the address turns it off', () async {
      final c = container();
      addTearDown(c.dispose);
      final prep = c.read(prepProvider.notifier);
      await prep.setUrl('https://example.com/tracker.json');
      await prep.setUrl('  ');
      expect(c.read(prepProvider).enabled, isFalse);
      expect(c.read(prepProvider).feed, isNull);
      expect(settings.getString(SettingsRepository.kPrepFeedCache), isNull);
    });
  });
}

class _FakeNotifications extends NotificationService {
  final scheduled = <DateTime, (String, String)>{};
  final shown = <String>[];

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> schedulePrepReminders(Map<DateTime, (String, String)> plan) async {
    scheduled
      ..clear()
      ..addAll(plan);
  }

  @override
  Future<void> cancelPrepReminders() async => scheduled.clear();

  @override
  Future<void> showPrepSummary(String title, String body) async => shown.add(body);
}
