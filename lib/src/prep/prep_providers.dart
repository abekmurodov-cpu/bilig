import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/settings_repository.dart';
import '../l10n/app_strings.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notification_service.dart';
import '../providers/settings_providers.dart';
import 'prep_feed.dart';

/// Reads the feed's text from its address; swapped out in tests.
final prepFetchProvider = Provider<Future<String> Function(Uri)>((ref) {
  return (uri) async {
    final resp = await http.get(uri, headers: {'Cache-Control': 'no-cache'})
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
    return resp.body;
  };
});

class PrepState {
  const PrepState({
    this.url,
    this.feed,
    this.reminders = false,
    this.loading = false,
    this.error,
  });

  /// The feed's address; with none the tracker is off and hidden.
  final String? url;
  final PrepFeed? feed;
  final bool reminders;
  final bool loading;
  final String? error;

  bool get enabled => url != null;

  PrepState copyWith({
    PrepFeed? feed,
    bool? reminders,
    bool? loading,
    String? error,
    bool clearError = false,
  }) =>
      PrepState(
        url: url,
        feed: feed ?? this.feed,
        reminders: reminders ?? this.reminders,
        loading: loading ?? this.loading,
        error: clearError ? null : error ?? this.error,
      );
}

/// The Prep tracker: its feed address, the last copy read (shown at once,
/// offline too), deadline reminders and the "new summary" banner.
class PrepNotifier extends Notifier<PrepState> {
  SettingsRepository get _s => ref.read(settingsRepositoryProvider);
  NotificationService get _service => ref.read(notificationServiceProvider);
  AppStrings get _strings => AppStrings(ref.read(languageProvider));

  @override
  PrepState build() {
    // Reminder texts follow a language change.
    ref.listen(languageProvider, (_, _) => _reschedule());
    final cached = _s.getString(SettingsRepository.kPrepFeedCache);
    PrepFeed? feed;
    if (cached != null) {
      try {
        feed = PrepFeed.parse(cached);
      } catch (_) {
        // A broken copy is replaced by the next read.
      }
    }
    return PrepState(
      url: _s.getString(SettingsRepository.kPrepFeedUrl),
      feed: feed,
      reminders: _s.getString(SettingsRepository.kPrepReminders) == 'true',
    );
  }

  /// Sets (or with an empty one, clears) the feed's address and reads it.
  Future<void> setUrl(String? url) async {
    final clean = url?.trim();
    final next = clean == null || clean.isEmpty ? null : clean;
    await _s.setString(SettingsRepository.kPrepFeedUrl, next);
    if (next == null) {
      await _s.setString(SettingsRepository.kPrepFeedCache, null);
      await _s.setString(SettingsRepository.kPrepSeenUpdated, null);
      await _service.cancelPrepReminders();
      state = PrepState(reminders: state.reminders);
      return;
    }
    state = PrepState(url: next, reminders: state.reminders);
    await refresh();
  }

  Future<void> setReminders(bool on) async {
    if (on && !await _service.requestPermission()) return;
    await _s.setString(SettingsRepository.kPrepReminders, on ? 'true' : 'false');
    state = state.copyWith(reminders: on);
    await _reschedule();
  }

  /// Reads the feed again. A summary newer than the last one seen is
  /// announced with a notification (not on the very first read).
  Future<void> refresh() async {
    final url = state.url;
    if (url == null || state.loading) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      state = state.copyWith(error: 'Not a link: $url');
      return;
    }
    state = state.copyWith(loading: true, clearError: true);
    try {
      final text = await ref.read(prepFetchProvider)(uri);
      final feed = PrepFeed.parse(text);
      await _s.setString(SettingsRepository.kPrepFeedCache, text);
      state = state.copyWith(feed: feed, loading: false);
      await _announce(feed);
      await _reschedule();
    } catch (e) {
      state = state.copyWith(
          loading: false, error: '$e'.replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _announce(PrepFeed feed) async {
    final stamp = feed.updated.toIso8601String();
    final seen = _s.getString(SettingsRepository.kPrepSeenUpdated);
    if (seen == stamp) return;
    await _s.setString(SettingsRepository.kPrepSeenUpdated, stamp);
    final summary = feed.summary;
    if (seen == null || summary == null || !state.reminders) return;
    final seenAt = DateTime.tryParse(seen);
    if (seenAt != null && !feed.updated.isAfter(seenAt)) return;
    final body = summary.priorities.isNotEmpty
        ? summary.priorities.take(3).map((p) => '• $p').join('\n')
        : summary.text;
    await _service.showPrepSummary(_strings.prepNewSummary, body);
  }

  Future<void> _reschedule() async {
    final feed = state.feed;
    if (!state.reminders || feed == null) {
      await _service.cancelPrepReminders();
      return;
    }
    final strings = _strings;
    await _service.schedulePrepReminders({
      for (final (at, item) in prepReminderTimes(feed,
          limit: NotificationService.prepReminderSlots))
        at: (
          strings.prepDue(item.due!.difference(
              DateTime(at.year, at.month, at.day)).inDays),
          item.title,
        ),
    });
  }
}

final prepProvider = NotifierProvider<PrepNotifier, PrepState>(PrepNotifier.new);
