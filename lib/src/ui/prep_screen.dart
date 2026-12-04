import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_strings.dart';
import '../prep/prep_feed.dart';
import '../prep/prep_providers.dart';
import 'theme.dart';

/// The Prep plan on Home: how the week went, the next deadline and overall
/// progress. Hidden until a feed address is set in Settings.
class PrepCard extends ConsumerWidget {
  const PrepCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prep = ref.watch(prepProvider);
    if (!prep.enabled) return const SizedBox.shrink();
    final strings = context.s;
    final theme = Theme.of(context);
    final feed = prep.feed;
    final next = feed?.upcoming().firstOrNull;
    final overdue = feed?.overdue().length ?? 0;
    final total = feed?.totalCount ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Material(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const PrepScreen())),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.flag_outlined,
                        color: theme.colorScheme.onSecondaryContainer),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(strings.prepTitle,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    if (feed?.summary != null) PacePill(feed!.summary!.pace),
                    const Icon(CupertinoIcons.chevron_right, size: 18),
                  ],
                ),
                const SizedBox(height: 8),
                if (feed == null)
                  Text(prep.error == null
                      ? strings.prepNoFeedYet
                      : strings.prepCouldNotLoad(prep.error!))
                else ...[
                  Text(
                    next == null
                        ? strings.prepNothingDue
                        : '${strings.prepNext}: ${next.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (next != null)
                    Text(strings.prepDue(next.daysLeft()!),
                        style: theme.textTheme.bodySmall),
                  if (overdue > 0)
                    Text('${strings.prepOverdue}: $overdue',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.error)),
                  if (total > 0) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                          value: feed.doneCount / total, minHeight: 6),
                    ),
                    const SizedBox(height: 4),
                    Text(strings.prepProgress(feed.doneCount, total),
                        style: theme.textTheme.bodySmall),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Ahead" / "On track" / "Behind" as a small coloured label.
class PacePill extends StatelessWidget {
  const PacePill(this.pace, {super.key});

  final PrepPace pace;

  @override
  Widget build(BuildContext context) {
    final label = context.s.prepPace(pace);
    if (label.isEmpty) return const SizedBox.shrink();
    final color = switch (pace) {
      PrepPace.ahead => Colors.teal,
      PrepPace.onTrack => Colors.green,
      PrepPace.behind => Colors.deepOrange,
      PrepPace.unknown => Colors.grey,
    };
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: TextStyle(
              fontFamily: appFont,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color.shade700)),
    );
  }
}

class PrepScreen extends ConsumerStatefulWidget {
  const PrepScreen({super.key});

  @override
  ConsumerState<PrepScreen> createState() => _PrepScreenState();
}

class _PrepScreenState extends ConsumerState<PrepScreen> {
  @override
  void initState() {
    super.initState();
    // Fresh numbers each time the screen opens.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => ref.read(prepProvider.notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    final prep = ref.watch(prepProvider);
    final feed = prep.feed;
    final loc = MaterialLocalizations.of(context);
    final trackerUrl = feed?.trackerUrl;
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.prepTitle),
        actions: [
          if (trackerUrl != null)
            IconButton(
              tooltip: strings.prepOpenTracker,
              icon: const Icon(Icons.open_in_new),
              onPressed: () => launchUrl(Uri.parse(trackerUrl),
                  mode: LaunchMode.externalApplication),
            ),
          IconButton(
            tooltip: strings.prepRefresh,
            icon: prep.loading
                ? const CupertinoActivityIndicator()
                : const Icon(Icons.refresh),
            onPressed: prep.loading
                ? null
                : () => ref.read(prepProvider.notifier).refresh(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(prepProvider.notifier).refresh(),
        child: ReadableBuilder(
          builder: (context, gutter) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
                    bottom: 24 + MediaQuery.paddingOf(context).bottom) +
                gutter,
            children: [
              if (prep.error != null)
                _Banner(
                  text: strings.prepCouldNotLoad(prep.error!),
                  color: theme.colorScheme.errorContainer,
                ),
              if (feed == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(strings.prepNoFeedYet, textAlign: TextAlign.center),
                )
              else ...[
                if (feed.summary != null) _SummaryCard(feed.summary!),
                if (feed.stats.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final e in feed.stats.entries)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text('${e.key}: ${e.value}'),
                          ),
                      ],
                    ),
                  ),
                ..._section(context, strings.prepOverdue, feed.overdue()),
                ..._section(
                    context, strings.prepComingUp, feed.upcoming().take(8).toList()),
                ..._section(context, strings.prepPath, feed.path),
                ..._section(context, strings.prepMilestones, feed.milestones),
                if (feed.applications.isNotEmpty) ...[
                  _Header(strings.prepApplications),
                  for (final a in feed.applications) _ApplicationTile(a),
                ],
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    strings.prepUpdated(
                        '${loc.formatMediumDate(feed.updated.toLocal())} '
                        '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(feed.updated.toLocal()))}'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _section(BuildContext context, String title, List<PrepItem> items) =>
      items.isEmpty
          ? const []
          : [_Header(title), for (final i in items) _ItemTile(i)];
}

class _Header extends StatelessWidget {
  const _Header(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 6),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.all(12),
        decoration:
            BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
        child: Text(text),
      );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard(this.summary);

  final PrepSummary summary;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(strings.prepThisWeek,
                      style: theme.textTheme.titleMedium),
                ),
                PacePill(summary.pace),
              ],
            ),
            if (summary.text.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(summary.text),
            ],
            if (summary.priorities.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(strings.prepPriorities,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              for (final p in summary.priorities)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('•  '),
                      Expanded(child: Text(p)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile(this.item);

  final PrepItem item;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final scheme = Theme.of(context).colorScheme;
    final days = item.daysLeft();
    final late = !item.isDone && days != null && days < 0;
    final (icon, color) = item.isDone
        ? (Icons.check_circle, Colors.green)
        : item.isStarted
            ? (Icons.timelapse, scheme.primary)
            : late
                ? (Icons.error_outline, scheme.error)
                : (Icons.radio_button_unchecked, scheme.outline);
    final subtitle = [
      if (item.area != null) item.area!,
      strings.prepStatus(item.status),
    ].join(' · ');
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color),
      title: Text(item.title,
          style: item.isDone
              ? TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: scheme.onSurfaceVariant)
              : null),
      subtitle: Text(subtitle),
      trailing: item.isDone || days == null
          ? null
          : Text(strings.prepDue(days),
              style: TextStyle(
                  color: late ? scheme.error : scheme.onSurfaceVariant,
                  fontWeight: late ? FontWeight.w600 : null)),
    );
  }
}

class _ApplicationTile extends StatelessWidget {
  const _ApplicationTile(this.app);

  final PrepApplication app;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final days = app.deadline
        ?.difference(DateUtils.dateOnly(DateTime.now()))
        .inDays;
    final link = app.link;
    return ListTile(
      dense: true,
      leading: const Icon(Icons.work_outline),
      title: Text(app.role == null ? app.company : '${app.company} — ${app.role}'),
      subtitle: Text([
        if (app.status != null) strings.prepStatus(app.status!),
        if (app.nextStep != null) app.nextStep!,
      ].join(' · ')),
      trailing: days == null || !app.isPending ? null : Text(strings.prepDue(days)),
      onTap: link == null
          ? null
          : () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication),
    );
  }
}
