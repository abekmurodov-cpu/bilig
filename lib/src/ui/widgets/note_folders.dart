import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_strings.dart';
import '../../materials/material_providers.dart';
import '../../models/knowledge_item.dart';
import '../../providers/knowledge_providers.dart';
import 'category_tree.dart';

/// A course's own colour, the same every time, so its folder is easy to spot.
Color folderColor(BuildContext context, String name) {
  final scheme = Theme.of(context).colorScheme;
  if (name == kUngroupedCategory) return scheme.outline;
  final hue = (name.toLowerCase().codeUnits.fold<int>(7, (h, c) => (h * 31 + c) & 0x7fffffff) % 360)
      .toDouble();
  final dark = Theme.of(context).brightness == Brightness.dark;
  return HSLColor.fromAHSL(1, hue, dark ? 0.55 : 0.5, dark ? 0.68 : 0.5).toColor();
}

/// A folder in Notes: a course, or a topic inside one. Shows how many notes
/// it holds and how many are learned; tapping opens it.
class FolderTile extends ConsumerWidget {
  const FolderTile({
    super.key,
    required this.name,
    required this.notes,
    required this.onTap,
    this.label,
    this.topics = 0,
    this.course = true,
    this.onMore,
  });

  /// The course (or topic) name.
  final String name;

  /// Shown instead of [name] (the ungrouped bucket in the interface language).
  final String? label;
  final List<KnowledgeItem> notes;

  /// Topic folders inside it.
  final int topics;

  /// A course rather than a topic: shows its materials too.
  final bool course;
  final VoidCallback onTap;

  /// Opens the course at a glance.
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.s;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = course ? folderColor(context, name) : scheme.primary;
    final learned = notes.where((n) => leafLook(n) == LeafLook.green).length;
    final materials = course && name != kUngroupedCategory
        ? ref.watch(courseMaterialsProvider(name)).length
        : 0;
    final details = [
      strings.notesCount(notes.length),
      if (topics > 0) '${strings.topics.toLowerCase()}: $topics',
      if (materials > 0) '📎 $materials',
    ].join('  ·  ');
    final dark = theme.brightness == Brightness.dark;
    return Material(
      // A sheet of paper: white on cream, lifted brown on dark.
      color: dark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  course ? CupertinoIcons.folder_fill : CupertinoIcons.folder,
                  color: color,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label ?? name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: notes.isEmpty ? 0 : learned / notes.length,
                              minHeight: 4,
                              color: color,
                              backgroundColor: scheme.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text('$learned/${notes.length}',
                            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ],
                ),
              ),
              if (onMore != null)
                IconButton(
                  tooltip: strings.moreActions,
                  onPressed: onMore,
                  icon: const Icon(Icons.more_horiz),
                )
              else
                const SizedBox(width: 6),
              Icon(Icons.chevron_right, color: scheme.outline),
            ],
          ),
        ),
      ),
    );
  }
}

/// The top of an open folder: back up a level, where you are, and the
/// folder's own actions.
class FolderHeader extends StatelessWidget {
  const FolderHeader({
    super.key,
    required this.path,
    required this.onUp,
    this.onTitle,
    this.actions = const [],
  });

  /// From the course down: ['Econ'] or ['Econ', 'Demand'].
  final List<String> path;
  final VoidCallback onUp;

  /// Tapping the name (opens the course at a glance).
  final VoidCallback? onTitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final above = path.length > 1 ? path[path.length - 2] : context.s.navNotes;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(left: 2, right: 8),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: onUp,
            icon: const Icon(CupertinoIcons.chevron_back, size: 20),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(above, overflow: TextOverflow.ellipsis),
            ),
          ),
          Icon(CupertinoIcons.chevron_right, size: 12, color: scheme.outline),
          const SizedBox(width: 6),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTitle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(path.last,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                    if (onTitle != null)
                      Icon(Icons.expand_more, size: 20, color: scheme.outline),
                  ],
                ),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// A small heading between folders and notes inside a folder.
class FolderSection extends StatelessWidget {
  const FolderSection(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
        child: Text(text,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}
