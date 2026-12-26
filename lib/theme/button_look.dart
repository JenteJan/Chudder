import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:chudder/models/settings/button_look_type.dart';
import 'package:chudder/util/localization_helper.dart';

export 'package:chudder/models/settings/button_look_type.dart';

/// The look's name and description for the settings.
extension ButtonLookLabels on ButtonLook {
  String label(BuildContext context) => switch (this) {
    ButtonLook.classic => context.localized.buttonLookClassic,
    ButtonLook.glass => context.localized.buttonLookGlass,
    ButtonLook.spotlight => context.localized.buttonLookSpotlight,
  };

  String description(BuildContext context) => switch (this) {
    ButtonLook.classic => context.localized.buttonLookClassicDesc,
    ButtonLook.glass => context.localized.buttonLookGlassDesc,
    ButtonLook.spotlight => context.localized.buttonLookSpotlightDesc,
  };
}

/// What a button is for, which decides its fill and shape in every look.
enum LookRole {
  /// The one main action of a page or sheet: Play, Sign in.
  primary,

  /// Everything beside it that has a fill: pickers, the details page's
  /// favourite / watched / more, Skip intro, secondary buttons.
  secondary,

  /// Text or an icon with nothing behind it until hovered or focused: the
  /// player's controls, toolbar icons, Cancel.
  plain,

  /// Something to pick from: genres, seasons, filters. Always a pill.
  chip,

  /// One of a row of joined choices; [LookButton.position] says which.
  segment,

  /// A tile in a grid: the ⋯ menu's quick settings.
  tile,

  /// A full-width row in a list, sheet or settings page.
  row,

  /// An entry in the side bar or another navigation list.
  nav,

  /// Something dangerous: Remove, Delete.
  danger,
}

/// How a focused control is marked.
enum FocusMark {
  /// A ring in the control's shape.
  ring,

  /// A light ring with a soft glow, the control grown a little.
  glow,

  /// The control lit: a near-white fill with dark content, grown a little.
  light,
}

/// The look's numbers, on the theme so every button reads the same ones.
@immutable
class ButtonLookData extends ThemeExtension<ButtonLookData> {
  const ButtonLookData({
    required this.look,
    required this.buttonRadius,
    required this.rowRadius,
    required this.tileRadius,
    required this.cardRadius,
    required this.primaryFill,
    required this.primaryContent,
    required this.secondaryFill,
    required this.secondaryContent,
    required this.secondaryBorder,
    required this.restContent,
    required this.hoverWash,
    required this.pressWash,
    required this.selectedFill,
    required this.selectedContent,
    required this.rowSelectedFill,
    required this.rowSelectedContent,
    required this.focusMark,
    required this.focusScale,
    required this.focusFill,
    required this.focusContent,
    required this.ringColor,
    required this.ringEdge,
    required this.dangerFill,
    required this.dangerContent,
    required this.blur,
  });

  final ButtonLook look;

  /// Corners of buttons, pickers and icon buttons; 999 is a pill.
  final double buttonRadius;
  final double rowRadius;
  final double tileRadius;
  final double cardRadius;

  final Color primaryFill;
  final Color primaryContent;
  final Color secondaryFill;
  final Color secondaryContent;

  /// A hairline round secondary fills (glass), or null.
  final Color? secondaryBorder;

  /// Content of a plain control at rest: full strength, or dimmed until it
  /// is hovered or focused (spotlight).
  final Color restContent;

  final Color hoverWash;
  final Color pressWash;

  /// A selected chip, segment or tile.
  final Color selectedFill;
  final Color selectedContent;

  /// A selected row or navigation entry, quieter than a chip.
  final Color rowSelectedFill;
  final Color rowSelectedContent;

  final FocusMark focusMark;
  final double focusScale;

  /// The fill and content of a lit control ([FocusMark.light]).
  final Color focusFill;
  final Color focusContent;

  /// Whether [ink] - the text colour a control is given by what it sits in -
  /// is a lit control's content: the control is drawn on a lit row, where
  /// its own light fill and words would vanish, so it turns over.
  bool isLitInk(Color? ink) => focusMark == FocusMark.light && ink == focusContent;

  /// The open entry of a navigation list - the side bar's page, the
  /// settings list's, the control panel's - the same everywhere: classic's
  /// quiet accent ground with the words in the accent; glass's chosen pane
  /// with its light outline, as a chosen chip; spotlight's chosen tint.
  (Color fill, Color content, Color? border) navSelected(ColorScheme scheme) => switch (look) {
        ButtonLook.classic => (rowSelectedFill, scheme.primary, null),
        ButtonLook.glass => (
            selectedFill,
            rowSelectedContent,
            // Light on dark; in a light theme a faint dark line, as the fill
            // under it is faint too.
            scheme.brightness == Brightness.dark ? ringColor.withValues(alpha: 0.55) : Colors.black.withValues(alpha: 0.16),
          ),
        ButtonLook.spotlight => (selectedFill, selectedContent, null),
      };

  final Color ringColor;
  final Color ringEdge;

  final Color dangerFill;
  final Color dangerContent;

  /// Whether the look frosts what is behind its panels, sheets and bars -
  /// glass alone. Not its buttons over a picture: those take a see-through
  /// fill (see [LookButton]).
  final bool blur;

  bool get pill => buttonRadius >= 999;

  /// The main button at rest. Glass's is a pane like the ones beside it with
  /// a bright rim, not solid white: a white button among frosted ones read as
  /// the selected one. [primaryFill] stays the look's solid light, for what is
  /// on or filled: a switch, a tick, a progress bar.
  ({Color fill, Color content, Color? border}) get mainButton => look == ButtonLook.glass
      ? (
          fill: ringColor.withValues(alpha: 0.16),
          content: secondaryContent,
          border: ringColor.withValues(alpha: 0.55),
        )
      : (fill: primaryFill, content: primaryContent, border: null);

  BorderRadius radiusFor(LookRole role) => BorderRadius.circular(switch (role) {
    LookRole.chip => 999,
    LookRole.segment => 4,
    LookRole.tile => tileRadius,
    LookRole.row || LookRole.nav => rowRadius,
    _ => buttonRadius,
  });

  factory ButtonLookData.forLook(ButtonLook look, ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    final ink = scheme.onSurface;
    switch (look) {
      case ButtonLook.classic:
        return ButtonLookData(
          look: look,
          buttonRadius: 12,
          rowRadius: 12,
          tileRadius: 12,
          cardRadius: 12,
          primaryFill: scheme.primary,
          primaryContent: scheme.onPrimary,
          secondaryFill: scheme.secondaryContainer,
          secondaryContent: scheme.onSecondaryContainer,
          secondaryBorder: null,
          restContent: ink,
          hoverWash: ink.withValues(alpha: 0.09),
          pressWash: ink.withValues(alpha: 0.14),
          selectedFill: scheme.primary,
          selectedContent: scheme.onPrimary,
          rowSelectedFill: scheme.primary.withValues(alpha: 0.14),
          rowSelectedContent: ink,
          focusMark: FocusMark.ring,
          focusScale: 1,
          focusFill: ink,
          focusContent: scheme.surface,
          ringColor: ink,
          ringEdge: scheme.surface,
          dangerFill: scheme.errorContainer,
          dangerContent: scheme.onErrorContainer,
          blur: false,
        );
      case ButtonLook.glass:
        final pane = dark ? Colors.white : Colors.black;
        return ButtonLookData(
          look: look,
          buttonRadius: 999,
          rowRadius: 14,
          tileRadius: 20,
          cardRadius: 14,
          primaryFill: dark ? Colors.white : scheme.inverseSurface,
          primaryContent: dark ? const Color(0xFF18121A) : scheme.onInverseSurface,
          secondaryFill: pane.withValues(alpha: 0.10),
          secondaryContent: ink,
          secondaryBorder: pane.withValues(alpha: 0.16),
          restContent: ink,
          hoverWash: pane.withValues(alpha: 0.10),
          pressWash: pane.withValues(alpha: 0.16),
          // Chosen is a brighter pane, not solid white: solid white is the
          // main action, and on a television a white chip read as the one
          // the remote was on.
          // In a light theme the pane is black, and at the dark theme's
          // strength it was a heavy grey disc: half as strong there.
          selectedFill: pane.withValues(alpha: dark ? 0.26 : 0.12),
          selectedContent: ink,
          rowSelectedFill: pane.withValues(alpha: dark ? 0.14 : 0.08),
          rowSelectedContent: ink,
          focusMark: FocusMark.glow,
          focusScale: 1.03,
          focusFill: pane.withValues(alpha: 0.22),
          focusContent: ink,
          ringColor: pane.withValues(alpha: 0.9),
          ringEdge: Colors.transparent,
          dangerFill: scheme.errorContainer,
          dangerContent: scheme.onErrorContainer,
          blur: true,
        );
      case ButtonLook.spotlight:
        return ButtonLookData(
          look: look,
          buttonRadius: 999,
          rowRadius: 14,
          tileRadius: 18,
          cardRadius: 12,
          primaryFill: scheme.primary,
          primaryContent: scheme.onPrimary,
          secondaryFill: ink.withValues(alpha: 0.08),
          secondaryContent: ink.withValues(alpha: 0.9),
          secondaryBorder: null,
          // Quiet, not faded: at 72% whole lists read as disabled.
          restContent: ink.withValues(alpha: 0.9),
          hoverWash: ink.withValues(alpha: 0.12),
          pressWash: ink.withValues(alpha: 0.18),
          selectedFill: scheme.primary.withValues(alpha: 0.16),
          selectedContent: scheme.primary,
          rowSelectedFill: scheme.primary.withValues(alpha: 0.12),
          rowSelectedContent: scheme.primary,
          focusMark: FocusMark.light,
          focusScale: 1.08,
          focusFill: dark ? const Color(0xFFF6EEF4) : scheme.inverseSurface,
          focusContent: dark ? const Color(0xFF17111A) : scheme.onInverseSurface,
          ringColor: ink,
          ringEdge: scheme.surface,
          dangerFill: scheme.errorContainer,
          dangerContent: scheme.onErrorContainer,
          blur: false,
        );
    }
  }

  /// The theme's look, or classic for a context with none (tests, overlays
  /// built before the theme).
  static ButtonLookData of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<ButtonLookData>() ?? ButtonLookData.forLook(ButtonLook.classic, theme.colorScheme);
  }

  @override
  ButtonLookData copyWith() => this;

  /// The look with its resting and chosen panes laid on [base], for controls
  /// that stand over pictures with nothing between.
  ButtonLookData onBase(Color base) => ButtonLookData(
    look: look,
    buttonRadius: buttonRadius,
    rowRadius: rowRadius,
    tileRadius: tileRadius,
    cardRadius: cardRadius,
    primaryFill: primaryFill,
    primaryContent: primaryContent,
    secondaryFill: Color.alphaBlend(secondaryFill, base),
    secondaryContent: secondaryContent,
    secondaryBorder: secondaryBorder,
    restContent: restContent,
    hoverWash: hoverWash,
    pressWash: pressWash,
    selectedFill: Color.alphaBlend(selectedFill, base),
    selectedContent: selectedContent,
    rowSelectedFill: rowSelectedFill,
    rowSelectedContent: rowSelectedContent,
    focusMark: focusMark,
    focusScale: focusScale,
    focusFill: focusFill,
    focusContent: focusContent,
    ringColor: ringColor,
    ringEdge: ringEdge,
    dangerFill: dangerFill,
    dangerContent: dangerContent,
    blur: blur,
  );

  @override
  ButtonLookData lerp(covariant ButtonLookData? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    double d(double a, double b) => lerpDouble(a, b, t)!;
    return ButtonLookData(
      look: t < 0.5 ? look : other.look,
      buttonRadius: d(buttonRadius, other.buttonRadius),
      rowRadius: d(rowRadius, other.rowRadius),
      tileRadius: d(tileRadius, other.tileRadius),
      cardRadius: d(cardRadius, other.cardRadius),
      primaryFill: c(primaryFill, other.primaryFill),
      primaryContent: c(primaryContent, other.primaryContent),
      secondaryFill: c(secondaryFill, other.secondaryFill),
      secondaryContent: c(secondaryContent, other.secondaryContent),
      secondaryBorder: Color.lerp(secondaryBorder, other.secondaryBorder, t),
      restContent: c(restContent, other.restContent),
      hoverWash: c(hoverWash, other.hoverWash),
      pressWash: c(pressWash, other.pressWash),
      selectedFill: c(selectedFill, other.selectedFill),
      selectedContent: c(selectedContent, other.selectedContent),
      rowSelectedFill: c(rowSelectedFill, other.rowSelectedFill),
      rowSelectedContent: c(rowSelectedContent, other.rowSelectedContent),
      focusMark: t < 0.5 ? focusMark : other.focusMark,
      focusScale: d(focusScale, other.focusScale),
      focusFill: c(focusFill, other.focusFill),
      focusContent: c(focusContent, other.focusContent),
      ringColor: c(ringColor, other.ringColor),
      ringEdge: c(ringEdge, other.ringEdge),
      dangerFill: c(dangerFill, other.dangerFill),
      dangerContent: c(dangerContent, other.dangerContent),
      blur: t < 0.5 ? blur : other.blur,
    );
  }
}

/// The theme with [look]'s numbers on it, and the Material buttons, chips and
/// segmented buttons drawn its way. Classic is the theme as it is built; the
/// others change what they must.
ThemeData applyButtonLook(ThemeData base, ButtonLook look) {
  final colors = base.colorScheme;
  final data = ButtonLookData.forLook(look, colors);
  var withData = base.copyWith(extensions: [...base.extensions.values.where((e) => e is! ButtonLookData), data]);
  if (look == ButtonLook.classic) return withData;
  if (look == ButtonLook.glass) {
    // Glass is monochrome: the accent leaked in everywhere a widget asks the
    // scheme for its primary (progress bars, rings, the nav's indicator,
    // selected borders, sliders) and read as pink paint on frosted white.
    // Its primary is the pane's own light; the accent stays in the
    // containers for the few places that tint with it.
    final dark = colors.brightness == Brightness.dark;
    withData = withData.copyWith(
      colorScheme: colors.copyWith(
        primary: dark ? Colors.white : colors.inverseSurface,
        onPrimary: dark ? const Color(0xFF18121A) : colors.onInverseSurface,
        surfaceTint: Colors.transparent,
      ),
    );
  }

  final shape = WidgetStatePropertyAll<OutlinedBorder>(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(data.buttonRadius)),
  );
  WidgetStateProperty<Color?> by({Color? rest, Color? focused, Color? hovered}) => WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.focused) && focused != null) return focused;
    if (s.contains(WidgetState.hovered) && hovered != null) return hovered;
    return rest;
  });
  final lit = data.focusMark == FocusMark.light;
  // As thick as the ring LookButton draws in this look.
  final focusSide = BorderSide(color: data.ringColor, width: look == ButtonLook.glass ? 3 : 2);
  final side = WidgetStateProperty.resolveWith<BorderSide?>((s) {
    if (s.contains(WidgetState.focused) && !lit) return focusSide;
    return data.secondaryBorder == null ? BorderSide.none : BorderSide(color: data.secondaryBorder!);
  });
  // Plain and filled buttons: only the focus ring, never glass's hairline -
  // that belongs to the see-through fills. Bare icon buttons (the window's
  // own caption buttons among them) stay bare.
  final ringOnly = WidgetStateProperty.resolveWith<BorderSide?>((s) {
    if (s.contains(WidgetState.focused) && !lit) return focusSide;
    return BorderSide.none;
  });
  final overlay = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.pressed)) return data.pressWash;
    if (s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)) return data.hoverWash;
    return null;
  });

  ButtonStyle secondary() => ButtonStyle(
    shape: shape,
    side: side,
    elevation: const WidgetStatePropertyAll(0),
    overlayColor: overlay,
    backgroundColor: by(rest: data.secondaryFill, focused: lit ? data.focusFill : null),
    foregroundColor: by(rest: data.secondaryContent, focused: lit ? data.focusContent : null),
    iconColor: by(rest: data.secondaryContent, focused: lit ? data.focusContent : null),
  );
  final plain = ButtonStyle(
    shape: shape,
    side: ringOnly,
    overlayColor: overlay,
    backgroundColor: by(focused: lit ? data.focusFill : null),
    foregroundColor: by(rest: data.restContent, hovered: colors.onSurface, focused: lit ? data.focusContent : null),
    iconColor: by(rest: data.restContent, hovered: colors.onSurface, focused: lit ? data.focusContent : null),
  );
  final primary = ButtonStyle(
    shape: shape,
    side: ringOnly,
    overlayColor: overlay,
    backgroundColor: by(focused: lit ? data.focusFill : null),
    foregroundColor: by(focused: lit ? data.focusContent : null),
  );
  final selectable = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.focused) && lit) return data.focusFill;
    return s.contains(WidgetState.selected) ? data.selectedFill : data.secondaryFill;
  });
  final selectableContent = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.focused) && lit) return data.focusContent;
    return s.contains(WidgetState.selected) ? data.selectedContent : data.secondaryContent;
  });

  final pane = colors.brightness == Brightness.dark ? Colors.white : Colors.black;
  final solidPane = Color.alphaBlend(pane.withValues(alpha: 0.08), colors.surfaceContainer.withValues(alpha: 0.94));
  final hairline = look == ButtonLook.glass ? BorderSide(color: pane.withValues(alpha: 0.14)) : BorderSide.none;
  final panelRadius = look == ButtonLook.spotlight ? 32.0 : 28.0;
  return withData.copyWith(
    iconButtonTheme: IconButtonThemeData(style: plain),
    textButtonTheme: TextButtonThemeData(style: plain),
    filledButtonTheme: FilledButtonThemeData(style: primary),
    elevatedButtonTheme: ElevatedButtonThemeData(style: secondary()),
    outlinedButtonTheme: OutlinedButtonThemeData(style: secondary()),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: side,
        elevation: const WidgetStatePropertyAll(0),
        overlayColor: overlay,
        backgroundColor: selectable,
        foregroundColor: selectableContent,
        iconColor: selectableContent,
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      color: selectable,
      side: WidgetStateBorderSide.resolveWith((s) {
        if (s.contains(WidgetState.focused) && !lit) return focusSide;
        return data.secondaryBorder == null ? BorderSide.none : BorderSide(color: data.secondaryBorder!);
      }),
      checkmarkColor: data.selectedContent,
      labelStyle: base.chipTheme.labelStyle?.copyWith(
        color: WidgetStateColor.resolveWith((s) {
          if (s.contains(WidgetState.focused) && lit) return data.focusContent;
          return s.contains(WidgetState.selected) ? data.selectedContent : data.secondaryContent;
        }),
      ),
    ),
    // Dialogs, sheets and menus take the look's surface: frosted-looking
    // translucent panels with a hairline for glass, bigger plain corners for
    // spotlight. (Real blur needs a BackdropFilter, which the app's own panel
    // helper adds; these are the Material defaults for everything else.)
    // Same tokens as LookPanel. Material's own dialogs and sheets cannot blur,
    // so glass gets the nearly solid pane the menus use; the hairline stays
    // on dialogs and menus but not on sheets, whose route draws it round the
    // whole (often transparent) sheet.
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: switch (look) {
        ButtonLook.glass => solidPane,
        ButtonLook.spotlight => colors.surfaceContainer,
        _ => colors.surfaceContainerHigh,
      },
      surfaceTintColor: Colors.transparent,
      elevation: look == ButtonLook.classic ? 6 : 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(panelRadius), side: hairline),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: switch (look) {
        ButtonLook.glass => solidPane,
        ButtonLook.spotlight => colors.surfaceContainer,
        _ => colors.surfaceContainerHigh,
      },
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(panelRadius))),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: switch (look) {
        ButtonLook.glass => solidPane,
        ButtonLook.spotlight => colors.surfaceContainer,
        _ => null,
      },
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look == ButtonLook.glass ? 20 : 22),
        side: hairline,
      ),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(data.rowRadius)),
      selectedColor: data.rowSelectedContent,
      selectedTileColor: data.rowSelectedFill,
    ),
    // Plain text fields take the look's field: a frosted pane with the
    // hairline in glass, a quiet tint in spotlight, rounded like the rows.
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: data.secondaryFill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(data.rowRadius),
        borderSide: data.secondaryBorder == null ? BorderSide.none : BorderSide(color: data.secondaryBorder!),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(data.rowRadius),
        borderSide: data.secondaryBorder == null ? BorderSide.none : BorderSide(color: data.secondaryBorder!),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(data.rowRadius),
        borderSide: BorderSide(color: look == ButtonLook.glass ? data.ringColor : colors.primary, width: 2),
      ),
    ),
    // Spinners and progress bars in the look's light: glass's white on a faint
    // white track, spotlight's accent on a quiet one. They kept Material's
    // default, the one unstyled thing on a glass loading screen.
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: look == ButtonLook.glass ? data.primaryFill.withValues(alpha: 1) : colors.primary,
      circularTrackColor: colors.onSurface.withValues(alpha: look == ButtonLook.glass ? 0.14 : 0.10),
      linearTrackColor: colors.onSurface.withValues(alpha: look == ButtonLook.glass ? 0.14 : 0.10),
      strokeCap: StrokeCap.round,
    ),
    // Toggles in the look's way. Glass: a frosted track with the hairline,
    // white once on with a dark thumb, like a selected glass chip. Spotlight:
    // a quiet track until on, then the accent. Focus keeps the theme's ring
    // on the track in both.
    switchTheme: base.switchTheme.copyWith(
      trackColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) return data.secondaryFill.withValues(alpha: 0.06);
        if (s.contains(WidgetState.selected)) {
          return look == ButtonLook.glass ? data.primaryFill : colors.primary;
        }
        // Off still reads as a switch: spotlight's quiet fill alone vanished.
        return look == ButtonLook.spotlight ? colors.onSurface.withValues(alpha: 0.16) : data.secondaryFill;
      }),
      thumbColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) {
          return look == ButtonLook.glass ? data.primaryContent : colors.onPrimary;
        }
        return look == ButtonLook.glass ? Colors.white.withValues(alpha: 0.85) : colors.onSurface.withValues(alpha: 0.7);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.focused)) return data.ringColor;
        if (s.contains(WidgetState.selected)) return Colors.transparent;
        return data.secondaryBorder ?? (look == ButtonLook.spotlight ? colors.onSurface.withValues(alpha: 0.4) : null);
      }),
      overlayColor: WidgetStatePropertyAll(data.hoverWash),
    ),
    checkboxTheme: base.checkboxTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(look == ButtonLook.glass ? 7 : 6)),
      fillColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) {
          return look == ButtonLook.glass ? data.primaryFill : colors.primary;
        }
        return look == ButtonLook.glass ? data.secondaryFill : Colors.transparent;
      }),
      checkColor: WidgetStatePropertyAll(look == ButtonLook.glass ? data.primaryContent : colors.onPrimary),
      side: WidgetStateBorderSide.resolveWith((s) {
        if (s.contains(WidgetState.focused)) return BorderSide(color: data.ringColor, width: 2);
        if (s.contains(WidgetState.selected)) return BorderSide.none;
        return BorderSide(color: data.secondaryBorder ?? data.restContent, width: 1.5);
      }),
      overlayColor: WidgetStatePropertyAll(data.hoverWash),
    ),
    radioTheme: base.radioTheme.copyWith(
      fillColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) return look == ButtonLook.glass ? data.primaryFill : colors.primary;
        return data.restContent;
      }),
      overlayColor: WidgetStatePropertyAll(data.hoverWash),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: look == ButtonLook.glass ? data.primaryFill.withValues(alpha: 0.9) : colors.primary,
      inactiveTrackColor: data.secondaryFill,
      thumbColor: look == ButtonLook.glass ? Colors.white : colors.primary,
      overlayColor: data.hoverWash,
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(data.pill ? 999 : 16),
        side: data.mainButton.border == null ? BorderSide.none : BorderSide(color: data.mainButton.border!),
      ),
      // Solid, as it floats over the page, in the main button's tone.
      backgroundColor: look == ButtonLook.glass
          ? Color.alphaBlend(data.mainButton.fill, colors.surfaceContainer.withValues(alpha: 1))
          : base.floatingActionButtonTheme.backgroundColor,
      foregroundColor: look == ButtonLook.glass
          ? data.mainButton.content
          : base.floatingActionButtonTheme.foregroundColor,
    ),
  );
}
