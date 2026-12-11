import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Bilig's clay, the colour of the logo's tile.
const Color brandSeed = Color(0xFFB4532A);

/// The paper look's colours: cream pages, warm ink and clay in light mode;
/// ink-brown pages, cream text and a brighter clay in dark mode.
ColorScheme paperScheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: brandSeed, brightness: brightness);
  return dark
      ? base.copyWith(
          primary: const Color(0xFFE08A5C),
          onPrimary: const Color(0xFF1A1410),
          primaryContainer: const Color(0xFF4A2A1A),
          onPrimaryContainer: const Color(0xFFF6D3BE),
          secondary: const Color(0xFFC9B79C),
          onSecondary: const Color(0xFF1C1A17),
          secondaryContainer: const Color(0xFF3A3229),
          onSecondaryContainer: const Color(0xFFEDE0CB),
          tertiary: const Color(0xFF8FC7A8),
          tertiaryContainer: const Color(0xFF1F3328),
          onTertiaryContainer: const Color(0xFFCDEBD9),
          surface: const Color(0xFF1C1A17),
          onSurface: const Color(0xFFEDE6D8),
          onSurfaceVariant: const Color(0xFFA79F90),
          surfaceDim: const Color(0xFF161412),
          surfaceBright: const Color(0xFF34302A),
          surfaceContainerLowest: const Color(0xFF141210),
          surfaceContainerLow: const Color(0xFF211E1A),
          surfaceContainer: const Color(0xFF25221E),
          surfaceContainerHigh: const Color(0xFF2E2A25),
          surfaceContainerHighest: const Color(0xFF38332D),
          outline: const Color(0xFF7D7466),
          outlineVariant: const Color(0xFF3A352E),
          inverseSurface: const Color(0xFFEDE6D8),
          onInverseSurface: const Color(0xFF2B2620),
          inversePrimary: const Color(0xFFB4532A),
          surfaceTint: Colors.transparent,
        )
      : base.copyWith(
          primary: const Color(0xFFB4532A),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFF6E4DA),
          onPrimaryContainer: const Color(0xFF5C2410),
          secondary: const Color(0xFF6E6455),
          onSecondary: Colors.white,
          secondaryContainer: const Color(0xFFEFE6D6),
          onSecondaryContainer: const Color(0xFF3B3328),
          tertiary: const Color(0xFF3F6E5A),
          tertiaryContainer: const Color(0xFFE1EDE6),
          onTertiaryContainer: const Color(0xFF1E3E31),
          surface: const Color(0xFFFBF7EF),
          onSurface: const Color(0xFF2B2620),
          onSurfaceVariant: const Color(0xFF6E6455),
          surfaceDim: const Color(0xFFEDE6D8),
          surfaceBright: const Color(0xFFFFFDF8),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF7F2E8),
          surfaceContainer: const Color(0xFFF1EADD),
          surfaceContainerHigh: const Color(0xFFEBE3D4),
          surfaceContainerHighest: const Color(0xFFE4DBCA),
          outline: const Color(0xFF8F8574),
          outlineVariant: const Color(0xFFE3D9C8),
          inverseSurface: const Color(0xFF2B2620),
          onInverseSurface: const Color(0xFFF3EBDD),
          inversePrimary: const Color(0xFFE08A5C),
          surfaceTint: Colors.transparent,
        );
}

/// The app's typeface (bundled, so the Mac and phones look alike and
/// Uzbek ʻ and Cyrillic render the same everywhere).
const String appFont = 'Inter';

/// The serif of the note paper, and of headings everywhere.
const String paperFont = 'SourceSerif';

/// Corner radius of cards, sheets and grouped sections.
const double cardRadius = 22;

/// Corner radius of fields and buttons.
const double controlRadius = 16;

/// The app's look, like a well-kept notebook: cream (or ink-brown) pages,
/// white cards with a hairline edge, serif headings, clay buttons.
ThemeData buildTheme(Brightness brightness) {
  final scheme = paperScheme(brightness);
  final dark = brightness == Brightness.dark;
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, fontFamily: appFont);
  final text = base.textTheme;
  final controlShape =
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius));
  const buttonSize = Size(64, 48);
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    textTheme: text.copyWith(
      // Big words are set in the paper's serif; everything else stays Inter.
      displayLarge: text.displayLarge?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      displayMedium: text.displayMedium?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      displaySmall: text.displaySmall?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      headlineLarge: text.headlineLarge?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      headlineMedium: text.headlineMedium?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      headlineSmall: text.headlineSmall?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      titleLarge: text.titleLarge?.copyWith(fontFamily: paperFont, fontWeight: FontWeight.w600),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
    // iOS everywhere: pages slide in from the right and swipe back, the back
    // button is a chevron.
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      for (final platform in TargetPlatform.values)
        platform: const CupertinoPageTransitionsBuilder(),
    }),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(CupertinoIcons.back, size: 28),
    ),
    // Pushed screens get a small centred title; tabs use [largeTitleBar].
    appBarTheme: AppBarTheme(
      centerTitle: true,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0.5,
      // The theme's text styles get their sizes later (per locale), so
      // styles set outside textTheme spell out their size.
      titleTextStyle: TextStyle(
          fontFamily: appFont,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          letterSpacing: -0.2),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      // White paper on cream (light), a lifted brown sheet (dark), each with
      // a hairline edge.
      color: dark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? 0.9 : 0.8)),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: dark ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide(color: scheme.error),
      ),
      floatingLabelStyle: TextStyle(color: scheme.primary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        shape: controlShape,
        textStyle: const TextStyle(fontFamily: appFont, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        shape: controlShape,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: controlShape),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cardRadius)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: controlShape,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
      iconColor: scheme.onSurfaceVariant,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      elevation: 0,
      backgroundColor: dark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
      indicatorColor: scheme.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontFamily: appFont,
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: scheme.surface,
      modalBackgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearTrackColor: scheme.surfaceContainerHighest,
      linearMinHeight: 6,
      borderRadius: BorderRadius.circular(3),
    ),
  );
}

/// The top bar of a tab: an iOS large title on the left.
AppBar largeTitleBar(
  BuildContext context, {
  required Widget title,
  List<Widget>? actions,
  PreferredSizeWidget? bottom,
}) =>
    AppBar(
      centerTitle: false,
      toolbarHeight: 64,
      titleTextStyle: TextStyle(
          fontFamily: paperFont,
          fontSize: 34,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
          letterSpacing: -0.4),
      title: title,
      actions: actions,
      bottom: bottom,
    );

/// iOS scrolling everywhere: lists bounce at the ends instead of glowing.
class IosScrollBehavior extends MaterialScrollBehavior {
  const IosScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}

/// The card a practice question sits on: lifted a little off the page.
BoxDecoration practiceCardDecoration(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: dark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
    borderRadius: BorderRadius.circular(24),
    border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    boxShadow: [
      BoxShadow(
        color: scheme.shadow.withValues(alpha: dark ? 0.3 : 0.06),
        blurRadius: 24,
        offset: const Offset(0, 8),
      ),
    ],
  );
}

/// Keeps content to a comfortable reading width on wide windows (a Mac, a
/// tablet), centred; on a phone it changes nothing.
///
/// The empty margins beside it still scroll what's inside (mouse wheel and
/// trackpad), so scrolling doesn't seem to stop working there. Plain lists
/// should prefer [ReadableBuilder], which makes the list itself full-width.
class ReadableWidth extends StatefulWidget {
  const ReadableWidth({super.key, required this.child, this.maxWidth = 760});

  final Widget child;
  final double maxWidth;

  @override
  State<ReadableWidth> createState() => _ReadableWidthState();
}

class _ReadableWidthState extends State<ReadableWidth> {
  final _content = GlobalKey();

  /// The outermost vertical list inside, if any.
  ScrollPosition? _scrollable() {
    ScrollPosition? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement &&
          e.state is ScrollableState &&
          (e.state as ScrollableState).position.axis == Axis.vertical) {
        found = (e.state as ScrollableState).position;
        return;
      }
      e.visitChildren(visit);
    }

    _content.currentContext?.visitChildElements(visit);
    return found;
  }

  void _scrollBy(double delta) {
    final position = _scrollable();
    if (position == null || delta == 0) return;
    position.pointerScroll(delta);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = box.maxWidth.isFinite
            ? ((box.maxWidth - widget.maxWidth) / 2).clamp(0.0, double.infinity)
            : 0.0;
        bool inMargin(Offset p) => p.dx < side || p.dx > box.maxWidth - side;
        final content = Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            key: _content,
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: widget.child,
          ),
        );
        if (side == 0) return content;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && inMargin(e.localPosition)) {
              _scrollBy(e.scrollDelta.dy);
            }
          },
          onPointerPanZoomUpdate: (e) {
            // Trackpad: fingers up scroll down.
            if (inMargin(e.localPosition)) _scrollBy(-e.panDelta.dy);
          },
          child: content,
        );
      });
}

/// For a list on a wide window: hands [builder] the side padding that keeps
/// the list's content at a readable width in the middle, while the list
/// itself spans the whole width, so scrolling works over the margins too and
/// the scrollbar sits at the window's edge. On a phone the padding is zero.
class ReadableBuilder extends StatelessWidget {
  const ReadableBuilder({super.key, required this.builder, this.maxWidth = 760});

  final Widget Function(BuildContext context, EdgeInsets gutter) builder;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = box.maxWidth.isFinite
            ? ((box.maxWidth - maxWidth) / 2).clamp(0.0, double.infinity)
            : 0.0;
        return builder(context, EdgeInsets.symmetric(horizontal: side));
      });
}
