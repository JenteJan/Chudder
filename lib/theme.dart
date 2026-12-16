import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:dynamic_color/dynamic_color.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/theme/fonts.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/util/custom_color_themes.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';

ColorScheme? generateDynamicColourSchemes(ColorScheme? theme, DynamicSchemeVariant dynamicSchemeVariant) {
  if (theme == null) return null;
  var base = ColorScheme.fromSeed(
    seedColor: theme.primary,
    dynamicSchemeVariant: dynamicSchemeVariant,
    brightness: theme.brightness,
  );

  var newScheme = _insertAdditionalColours(base);

  return newScheme.harmonized();
}

ColorScheme _insertAdditionalColours(ColorScheme scheme) => scheme.copyWith(
      surface: scheme.surface,
      surfaceDim: scheme.surfaceDim,
      surfaceBright: scheme.surfaceBright,
      surfaceContainerLowest: scheme.surfaceContainerLowest,
      surfaceContainerLow: scheme.surfaceContainerLow,
      surfaceContainer: scheme.surfaceContainer,
      surfaceContainerHigh: scheme.surfaceContainerHigh,
      surfaceContainerHighest: scheme.surfaceContainerHighest,
    );

/// Folds a second brand colour into a scheme grown from the first.
///
/// Material would have an accent land on secondary and tertiary. This app asks
/// for those five times between them and for the container roles more than
/// sixty, so an accent confined to where Material intends it would never
/// actually be seen. It takes the container families too, which is where a
/// second colour shows up in this app: the selected navigation pill, the chips
/// on a detail page, filled tonal buttons.
///
/// Every role is lifted from a single accent-seeded scheme, so each colour
/// arrives with the `on` colour Material paired to it and contrast survives the
/// swap. Applied after harmonisation on purpose — harmonising drags colours
/// toward the primary, which is exactly what would mute the yellow.
ColorScheme applyAccent(ColorScheme base, Color accent, DynamicSchemeVariant variant) {
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: base.brightness,
    dynamicSchemeVariant: variant,
  );
  return base.copyWith(
    primaryContainer: scheme.primaryContainer,
    onPrimaryContainer: scheme.onPrimaryContainer,
    secondary: scheme.primary,
    onSecondary: scheme.onPrimary,
    secondaryContainer: scheme.primaryContainer,
    onSecondaryContainer: scheme.onPrimaryContainer,
    tertiary: scheme.primary,
    onTertiary: scheme.onPrimary,
    tertiaryContainer: scheme.primaryContainer,
    onTertiaryContainer: scheme.onPrimaryContainer,
  );
}

class FladderTheme {
  static RoundedRectangleBorder get smallShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  static RoundedRectangleBorder get defaultShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  static RoundedRectangleBorder get largeShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(32));

  static BoxDecoration get defaultPosterDecoration => BoxDecoration(
        borderRadius: FladderTheme.smallShape.borderRadius,
        border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
      );

  static ThemeData theme(
    ColorScheme? colorScheme,
    DynamicSchemeVariant dynamicSchemeVariant, {
    Color? accent,
    ButtonLook? look,
  }) {
    // Unset, the look a test run asks for (--dart-define=CHUDDER_TEST_LOOK=glass),
    // so the whole suite can be rendered in each look; Classic otherwise. The
    // app always passes the user's look.
    look ??= ButtonLook.values.asNameMap()[const String.fromEnvironment('CHUDDER_TEST_LOOK')] ?? ButtonLook.classic;
    final ColorScheme? generated = generateDynamicColourSchemes(colorScheme, dynamicSchemeVariant);
    final ColorScheme? scheme =
        generated != null && accent != null ? applyAccent(generated, accent, dynamicSchemeVariant) : generated;

    // What a focused button wears: the one ring the whole app uses - see
    // [FocusRing]. The ring used to be the theme's primary, which on most themes is a pastel
    // and on a filled button had to be swapped for onPrimary to show at all;
    // now every family wears the same mark, whatever it is filled with.
    final colors = scheme ?? defaultScheme(Brightness.dark);
    final buttonSides = focusRingSide(colors);
    final focusWash = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.focused) ? focusRingColor(colors).withValues(alpha: 0.25) : null,
    );

    final textTheme = FladderFonts.rubikTextTheme(
      const TextTheme(),
    );
    final built = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      // What a plain list row or ink well shows when it is selected: Material's
      // own wash, but in the ring's colour and strong enough to see. The rows
      // of the player's option sheets are these.
      focusColor: focusRingColor(colors).withValues(alpha: 0.25),
      sliderTheme: SliderThemeData(
        trackHeight: 8,
        thumbColor: colorScheme?.onSurface,
        valueIndicatorColor: colorScheme?.primaryContainer,
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme?.onPrimaryContainer,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 3,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: smallShape,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
        collapsedShape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
      ),
      // Round ends on every spinner and bar, in every look; the looks colour
      // them in applyButtonLook.
      progressIndicatorTheme: const ProgressIndicatorThemeData(strokeCap: StrokeCap.round),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme?.secondaryContainer,
        foregroundColor: scheme?.onSecondaryContainer,
        shape: defaultShape,
        // Flat, as every other control in the app.
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme?.secondary,
        behavior: SnackBarBehavior.fixed,
        shape: RoundedRectangleBorder(borderRadius: FladderTheme.defaultShape.borderRadius),
        elevation: 5,
        dismissDirection: DismissDirection.horizontal,
      ),
      tooltipTheme: TooltipThemeData(
        textAlign: TextAlign.center,
        waitDuration: const Duration(milliseconds: 500),
        textStyle: TextStyle(
          color: scheme?.onSurface,
        ),
        decoration: BoxDecoration(
          borderRadius: defaultShape.borderRadius,
          color: scheme?.surface,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const Icon(Icons.check_rounded);
          }
          return null;
        }),
        // A selected switch wears the ring on its track. Material's own mark
        // is a faint halo behind the thumb, which nobody has ever noticed.
        trackOutlineWidth: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? kFocusRingWidth : 1,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? focusRingColor(colors) : null,
        ),
        overlayColor: focusWash,
      ),
      navigationBarTheme: const NavigationBarThemeData(),
      // The one dim behind every dialog and sheet; see [ModalScrim].
      dialogTheme: DialogThemeData(shape: defaultShape, barrierColor: ModalScrim.baseOf(colors)),
      scrollbarTheme: ScrollbarThemeData(
          radius: const Radius.circular(16),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered)) {
              return colorScheme?.primary;
            }
            return null;
          })),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
        ),
        overlayColor: focusWash,
      ),
      radioTheme: RadioThemeData(overlayColor: focusWash),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme?.surface,
        modalBarrierColor: ModalScrim.baseOf(colors),
      ),
      buttonTheme: ButtonThemeData(shape: defaultShape),
      // A pill, as every chip in the app is.
      chipTheme: ChipThemeData(
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(width: kFocusRingWidth, color: focusRingColor(colors))
              : BorderSide.none,
        ),
        shape: const StadiumBorder(),
        // The one selected style and the one unselected tint.
        color: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme?.primary : scheme?.surfaceContainerHighest,
        ),
        checkmarkColor: scheme?.onPrimary,
        labelStyle: textTheme.labelLarge?.copyWith(
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected) ? colors.onPrimary : colors.onSurface,
          ),
          fontWeight: FontWeight.w600,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: defaultShape,
        color: scheme?.secondaryContainer,
        iconColor: scheme?.onSecondaryContainer,
        surfaceTintColor: scheme?.onSecondaryContainer,
      ),
      // The button shape, as the app's own rows (FocusButton) have it.
      listTileTheme: ListTileThemeData(
        shape: smallShape,
      ),
      dividerTheme: DividerThemeData(
        indent: 6,
        endIndent: 6,
        color: scheme?.onSurface.withAlpha(30),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          // Selected is primary, as on every chip and choice in the app;
          // the rest the one unselected tint.
          backgroundColor: WidgetStateProperty.resolveWith((state) {
            if (state.contains(WidgetState.selected)) return scheme?.primary;
            return scheme?.surfaceContainerHighest;
          }),
          foregroundColor: WidgetStateProperty.resolveWith(
            (state) => state.contains(WidgetState.selected) ? scheme?.onPrimary : scheme?.onSurface,
          ),
          iconColor: WidgetStateProperty.resolveWith(
            (state) => state.contains(WidgetState.selected) ? scheme?.onPrimary : scheme?.onSurface,
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8, horizontal: 12)),
          elevation: const WidgetStatePropertyAll(0),
          side: buttonSides,
        ),
      ),
      // An icon button is not turned inside out. Half the icons in the app
      // are given a colour of their own - white over artwork, a tone of the
      // surface in a header - and an icon painted in the fill's own colour is
      // no icon at all. The ring, and a wash of the ring's colour laid over
      // whatever fill the button has, which every icon colour survives.
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          side: buttonSides,
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused) ? focusRingColor(colors).withValues(alpha: 0.3) : null,
          ),
        ),
      ),
      // Three fill levels in the whole app: filled (the one main action),
      // tonal (the rest) and plain (text and icons). Elevated is tonal, flat.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          side: buttonSides,
          elevation: const WidgetStatePropertyAll(0),
          backgroundColor: WidgetStatePropertyAll(scheme?.secondaryContainer),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          side: buttonSides,
        ),
      ),
      // Outlined is tonal too: an outline was a fourth look for the same job.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          side: buttonSides,
          backgroundColor: WidgetStatePropertyAll(scheme?.secondaryContainer),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(smallShape),
          side: buttonSides,
        ),
      ),
      textTheme: textTheme.copyWith(
        titleMedium: textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    // Every button drawn the way the chosen look draws it.
    return applyButtonLook(built, look);
  }

  static ColorScheme defaultScheme(Brightness brightness) {
    return ColorScheme.fromSeed(seedColor: ColorThemes.fladder.color, brightness: brightness);
  }

  /// The system's own Chinese fonts, asked for by name ahead of whatever the
  /// engine falls back to on its own, which was drawing Chinese badly on
  /// Windows: its pick can be a face made for another CJK language, whose
  /// shapes differ for the characters they share. A name a system does not
  /// have is skipped, so a phone that is not a Xiaomi passes over theirs.
  ///
  /// Nothing on the web, where the browser chooses, or on Linux, where
  /// fontconfig does.
  static List<String> get cjkFontFallback {
    if (kIsWeb) return const [];
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows => const ['Microsoft YaHei'],
      TargetPlatform.macOS || TargetPlatform.iOS => const ['.AppleSystemUIFont', 'PingFang SC'],
      TargetPlatform.android => const ['sans-serif', 'miui', 'mipro'],
      TargetPlatform.linux || TargetPlatform.fuchsia => const [],
    };
  }

  /// [theme] with [cjkFontFallback] behind every text style.
  static ThemeData withCjkFontFallback(ThemeData theme) {
    final fallback = cjkFontFallback;
    if (fallback.isEmpty) return theme;
    return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamilyFallback: fallback),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamilyFallback: fallback),
    );
  }
}
