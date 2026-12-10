import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../capture/share_inbox.dart';
import '../data/auto_backup.dart';
import '../l10n/app_strings.dart';
import 'widgets/file_io.dart';
import '../llm/quiz_prep.dart';
import '../notifications/notification_providers.dart';
import '../platform/due_signals.dart';
import '../prep/prep_providers.dart';
import '../providers/navigation.dart';
import '../providers/settings_providers.dart';
import '../providers/knowledge_providers.dart';
import '../sync/sync_providers.dart';
import 'bulk_add_screen.dart';
import 'capture_screen.dart';
import 'data_section.dart';
import 'home_screen.dart';
import 'notes_screen.dart';
import 'widgets/app_logo.dart';
import 'practice/practice_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';

/// Top-level navigation: a persistent iOS tab bar over four tabs. Each tab
/// hosts its own [Scaffold] (app bar / FAB), so screens keep their own chrome
/// while sharing the bottom bar. Tab state is kept alive with an [IndexedStack].
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {

  @override
  void initState() {
    super.initState();
    // Best-effort silent pull on startup when a sync backend is attached.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _autoSync();
      _autoBackup();
      _scheduleSignals();
      // The Prep plan's newest summary and deadlines (a no-op when unset).
      ref.read(prepProvider.notifier).refresh();
      ShareInbox.listen(_openShared);
      final initial = await ShareInbox.takeInitial();
      if (initial != null) _openShared(initial);
    });
  }

  /// Shared text or a photo opens the right capture screen: a photo is read
  /// into notes, a short text becomes one note, a longer one is split.
  void _openShared(SharedContent content) {
    if (!mounted) return;
    final image = content.image;
    final text = content.text ?? '';
    final file = content.file;
    if (file != null) {
      openNotesFile(context, ref, content.fileName ?? 'shared.bilig', file);
    } else if (image != null) {
      openBulkAdd(context, BulkSource.photo, image: image);
    } else if (text.length <= 160 && !text.contains('\n')) {
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CaptureScreen(initialFront: text)));
    } else {
      openBulkAdd(context, BulkSource.text, text: text);
    }
  }

  /// The weekly safety copy, once the notes have loaded.
  Future<void> _autoBackup() async {
    try {
      final notes = await ref.read(knowledgeListProvider.future);
      await AutoBackup.runIfDue(
          notes, ref.read(imageStoreProvider), ref.read(settingsRepositoryProvider));
    } catch (_) {
      // Best effort: a failed copy is tried again next start.
    }
  }

  Future<void> _autoSync() async {
    final controller = ref.read(syncControllerProvider);
    if (controller == null) return;
    try {
      await controller.syncNow();
      if (mounted) ref.invalidate(knowledgeListProvider);
    } catch (_) {
      // Silent — the user can retry from Settings and see the error there.
    }
  }

  static const _tabs = [
    HomeScreen(),
    NotesScreen(),
    PracticeScreen(),
    SettingsScreen(),
  ];

  Timer? _signalTimer;

  @override
  void dispose() {
    _signalTimer?.cancel();
    super.dispose();
  }

  /// Refreshes the Dock badge / home-screen widget shortly after notes
  /// change (a review session changes them many times).
  void _scheduleSignals() {
    _signalTimer?.cancel();
    _signalTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      DueSignals.update(ref.read(notesSortedProvider), context.s);
      // Reminder texts follow the due counts.
      ref.read(reminderProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the background quiz generator alive for the whole session.
    ref.listen(quizPrepProvider, (_, _) {});
    ref.listen(knowledgeListProvider, (_, _) => _scheduleSignals());
    final tab = ref.watch(shellTabProvider);
    final stack = IndexedStack(
      index: tab,
      children: [
        // Hidden tabs stay alive but stop animating (the swaying trees).
        for (var i = 0; i < _tabs.length; i++)
          TickerMode(enabled: i == tab, child: _tabs[i]),
      ],
    );
    return _Shortcuts(
      onCapture: _openCapture,
      child: _DropZone(
        onDrop: _openDropped,
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= wideLayout
              ? Scaffold(
                  body: Row(
                    children: [
                      _Rail(tab: tab, extended: box.maxWidth >= 1200, onCapture: _openCapture),
                      const VerticalDivider(width: 1),
                      Expanded(child: stack),
                    ],
                  ),
                )
              : Scaffold(
                  // The tab bar floats: content scrolls on under it.
                  extendBody: true,
                  body: stack,
                  bottomNavigationBar: _BottomBar(tab: tab, onCapture: _openCapture),
                ),
        ),
      ),
    );
  }

  /// A new note slides up as a sheet, like composing on iOS.
  void _openCapture() => Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: true, builder: (_) => const CaptureScreen()));

  /// Files dropped on the window: a picture becomes notes, a notes file or
  /// deck is opened, and text is split into notes.
  Future<void> _openDropped(List<(String, Uint8List)> files) async {
    for (final (name, bytes) in files) {
      if (!mounted) return;
      final lower = name.toLowerCase();
      if (RegExp(r'\.(png|jpe?g|webp|heic|gif)$').hasMatch(lower)) {
        await openBulkAdd(context, BulkSource.photo, image: bytes);
      } else if (RegExp(r'\.(md|markdown)$').hasMatch(lower)) {
        await openBulkAdd(context, BulkSource.text, text: utf8.decode(bytes, allowMalformed: true));
      } else {
        await openNotesFile(context, ref, name, bytes);
      }
    }
  }
}

/// Wider than this (a Mac window, a tablet), the tabs move to a side rail.
const double wideLayout = 840;

/// The floating tab bar: a rounded glass capsule over the content with a
/// highlight that slides to the chosen tab, and the round Capture button in
/// the middle, raised so it sits half above the bar.
class _BottomBar extends ConsumerWidget {
  const _BottomBar({required this.tab, required this.onCapture});

  final int tab;
  final VoidCallback onCapture;

  static const double height = 64;

  /// The Capture button, and how far it rises above the bar.
  static const double button = 62;
  static const double rise = 30;

  /// The ring around the Capture button that cuts it out of the bar.
  static const double ring = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.s;
    final scheme = Theme.of(context).colorScheme;
    final tabs = [
      (CupertinoIcons.house, CupertinoIcons.house_fill, strings.navHome),
      (CupertinoIcons.book, CupertinoIcons.book_fill, strings.navNotes),
      (CupertinoIcons.bolt, CupertinoIcons.bolt_fill, strings.navPractice),
      (CupertinoIcons.gear_alt, CupertinoIcons.gear_alt_fill, strings.navSettings),
    ];
    // Five slots: two tabs, the Capture gap, two tabs.
    int slotOf(int i) => i < 2 ? i : i + 1;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final outer = button + ring * 2;

    Widget item(int i) => _TabItem(
          icon: i == tab ? tabs[i].$2 : tabs[i].$1,
          label: tabs[i].$3,
          color: i == tab ? scheme.primary : scheme.onSurface,
          selected: i == tab,
          onTap: () {
            if (i != tab) HapticFeedback.selectionClick();
            ref.read(shellTabProvider.notifier).go(i);
          },
        );

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 14),
      child: SizedBox(
        height: height + rise,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: height,
              child: _Glass(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = (box.maxWidth - 8) / 5;
                    return Stack(
                      children: [
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.easeOutBack,
                          left: 4 + slotOf(tab) * width,
                          top: 4,
                          bottom: 4,
                          width: width,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(height / 2),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            children: [
                              item(0),
                              item(1),
                              const Spacer(),
                              item(2),
                              item(3),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Positioned(
              top: 0,
              child: Tooltip(
                message: strings.capture,
                child: Semantics(
                  button: true,
                  label: strings.capture,
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      onCapture();
                    },
                    child: Container(
                      width: outer,
                      height: outer,
                      padding: const EdgeInsets.all(ring),
                      decoration: BoxDecoration(
                        // The page's own colour, so the button looks cut
                        // into the bar.
                        color: Theme.of(context).scaffoldBackgroundColor,
                        shape: BoxShape.circle,
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color.lerp(scheme.primary, Colors.white, 0.12)!,
                              scheme.primary,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.4),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Icon(CupertinoIcons.add, size: 30, color: scheme.onPrimary),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Frosted glass: blurs what scrolls underneath, with a soft shadow and a
/// thin light rim.
class _Glass extends StatelessWidget {
  const _Glass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shape = BorderRadius.circular(_BottomBar.height / 2);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.4 : 0.1),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: (dark ? scheme.surfaceContainerHigh : Colors.white)
                  .withValues(alpha: dark ? 0.72 : 0.78),
              borderRadius: shape,
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.12)
                    : scheme.outlineVariant.withValues(alpha: 0.5),
                width: 0.7,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 23, color: color),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: appFont,
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// The tabs down the side on wide screens, with Capture on top.
class _Rail extends ConsumerWidget {
  const _Rail({required this.tab, required this.extended, required this.onCapture});

  final int tab;
  final bool extended;
  final VoidCallback onCapture;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.s;
    final scheme = Theme.of(context).colorScheme;
    return NavigationRail(
      extended: extended,
      minExtendedWidth: 210,
      backgroundColor: scheme.surfaceContainerLow,
      selectedIndex: tab,
      onDestinationSelected: (i) => ref.read(shellTabProvider.notifier).go(i),
      leading: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 16),
        child: Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLogo(size: 36),
                if (extended) ...[
                  const SizedBox(width: 10),
                  Text('Bilig', style: Theme.of(context).textTheme.titleLarge),
                ],
              ],
            ),
            const SizedBox(height: 18),
            Tooltip(
              message: '${strings.capture}  (${_mod()}N)',
              child: extended
                  ? FloatingActionButton.extended(
                      heroTag: 'capture',
                      elevation: 0,
                      onPressed: onCapture,
                      icon: const Icon(Icons.add),
                      label: Text(strings.capture),
                    )
                  : FloatingActionButton(
                      heroTag: 'capture',
                      elevation: 0,
                      onPressed: onCapture,
                      child: const Icon(Icons.add),
                    ),
            ),
          ],
        ),
      ),
      destinations: [
        NavigationRailDestination(
          icon: const Icon(CupertinoIcons.house),
          selectedIcon: const Icon(CupertinoIcons.house_fill),
          label: Text(strings.navHome),
        ),
        NavigationRailDestination(
          icon: const Icon(CupertinoIcons.book),
          selectedIcon: const Icon(CupertinoIcons.book_fill),
          label: Text(strings.navNotes),
        ),
        NavigationRailDestination(
          icon: const Icon(CupertinoIcons.bolt),
          selectedIcon: const Icon(CupertinoIcons.bolt_fill),
          label: Text(strings.navPractice),
        ),
        NavigationRailDestination(
          icon: const Icon(CupertinoIcons.gear_alt),
          selectedIcon: const Icon(CupertinoIcons.gear_alt_fill),
          label: Text(strings.navSettings),
        ),
      ],
    );
  }
}

bool get _isMac => defaultTargetPlatform == TargetPlatform.macOS;

/// "⌘" on a Mac, "Ctrl+" elsewhere.
String _mod() => _isMac ? '⌘' : 'Ctrl+';

/// Keyboard shortcuts anywhere in the app: ⌘N new note, ⌘F search notes,
/// ⌘1–4 switch tabs (Ctrl on other systems).
class _Shortcuts extends ConsumerWidget {
  const _Shortcuts({required this.child, required this.onCapture});

  final Widget child;
  final VoidCallback onCapture;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    SingleActivator key(LogicalKeyboardKey k) =>
        SingleActivator(k, meta: _isMac, control: !_isMac);
    void tab(int i) => ref.read(shellTabProvider.notifier).go(i);
    return CallbackShortcuts(
      bindings: {
        key(LogicalKeyboardKey.keyN): onCapture,
        key(LogicalKeyboardKey.keyF): () {
          tab(ShellTab.notes);
          ref.read(notesSearchFocusProvider.notifier).request();
        },
        key(LogicalKeyboardKey.digit1): () => tab(ShellTab.home),
        key(LogicalKeyboardKey.digit2): () => tab(ShellTab.notes),
        key(LogicalKeyboardKey.digit3): () => tab(ShellTab.practice),
        key(LogicalKeyboardKey.digit4): () => tab(ShellTab.settings),
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}

/// On desktops, files can be dropped on the window to make notes.
class _DropZone extends StatefulWidget {
  const _DropZone({required this.child, required this.onDrop});

  final Widget child;
  final Future<void> Function(List<(String, Uint8List)> files) onDrop;

  @override
  State<_DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<_DropZone> {
  bool _over = false;

  static bool get _desktop =>
      !kIsWeb &&
      const {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}
          .contains(defaultTargetPlatform);

  @override
  Widget build(BuildContext context) {
    if (!_desktop) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = ownDropTargets == 0),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) async {
        setState(() => _over = false);
        // A screen on top (course materials) takes this drop itself.
        if (ownDropTargets > 0) return;
        final files = [
          for (final f in details.files) (f.name, await f.readAsBytes()),
        ];
        await widget.onDrop(files);
      },
      child: Stack(
        children: [
          widget.child,
          if (_over)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: scheme.primary.withValues(alpha: 0.08),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: scheme.primary, width: 2),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_download_outlined, size: 40, color: scheme.primary),
                        const SizedBox(height: 8),
                        Text(context.s.dropToAdd,
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(context.s.dropKinds,
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
