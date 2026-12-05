import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/frozen_frost.dart';

/// A surface that floats over the app - a dialog, a sheet, the player's
/// panels, a snack - drawn the way the chosen [ButtonLook] draws it, so what
/// opens matches the buttons on it:
///
/// - classic: the Material dialog surface, raised a little;
/// - glass: frosted - what is behind blurred through a dark, see-through pane
///   with a light hairline round it and 28 px corners;
/// - spotlight: a plain surface with bigger corners and no shadow, the rows on
///   it lighting up as they are landed on.
///
/// The one panel in the app: dialogs, bottom sheets and the player's side
/// panels all go through it, so a sheet looks the same in the player and out
/// of it and none can drift apart. The theme's dialog, sheet and menu
/// defaults are set from the same [fillFor] / [hairlineFor] / [radiusFor].
class LookPanel extends StatelessWidget {
  const LookPanel({
    required this.child,
    this.radius,
    this.color,
    this.padding = EdgeInsets.zero,
    this.elevation = 3,
    this.shape,
    this.blur = true,
    super.key,
  });

  final Widget child;

  /// Corners for every look; null takes the look's own ([radiusFor]).
  final BorderRadius? radius;

  /// The classic fill; null takes [fillFor]. Glass and spotlight keep
  /// theirs, so a panel reads the same wherever it opens.
  final Color? color;
  final EdgeInsetsGeometry padding;

  /// Classic only.
  final double elevation;

  /// A shape other than a rounded rectangle - a side panel with only its
  /// leading edge drawn - given the look's hairline. Wins over [radius].
  final ShapeBorder Function(BorderSide hairline)? shape;

  /// Glass only: frost what is behind. Off for panels that sit on the plain
  /// page (the settings groups), where there is nothing to frost and a
  /// BackdropFilter per group would only cost frames while scrolling.
  final bool blur;

  /// How hard glass frosts what is behind it.
  static const double blurSigma = 16;

  /// The title of every panel - a dialog's, a sheet's header, the player's
  /// side panels - in every look: one type, so no two panels name themselves
  /// in different voices.
  static TextStyle titleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return (theme.textTheme.headlineSmall ?? const TextStyle(fontSize: 24)).copyWith(
      fontWeight: FontWeight.w700,
      color: theme.colorScheme.onSurface,
    );
  }

  /// The line under a panel's title.
  static TextStyle subtitleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14)).copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
  }

  /// The corners a panel has in [look], for a caller that clips to them.
  static BorderRadius radiusFor(ButtonLook look, {BorderRadius? classic}) => switch (look) {
    ButtonLook.classic => classic ?? BorderRadius.circular(28),
    ButtonLook.glass => BorderRadius.circular(28),
    ButtonLook.spotlight => BorderRadius.circular(32),
  };

  /// The panel's fill in [look].
  ///
  /// Glass is the surface at 70% with a white (black in a light theme) 6%
  /// over it: see-through enough that the blurred picture shows, dark enough
  /// that text on it reads over a bright poster.
  static Color fillFor(ButtonLook look, ColorScheme scheme) => switch (look) {
    ButtonLook.classic => scheme.surfaceContainerHigh,
    ButtonLook.glass => Color.alphaBlend(_pane(scheme).withValues(alpha: 0.06), scheme.surface.withValues(alpha: 0.7)),
    ButtonLook.spotlight => scheme.surfaceContainer,
  };

  /// The line round the panel in [look]: a light hairline for glass, none
  /// for the others.
  static BorderSide hairlineFor(ButtonLook look, ColorScheme scheme) => switch (look) {
    ButtonLook.glass => BorderSide(color: _pane(scheme).withValues(alpha: 0.14)),
    _ => BorderSide.none,
  };

  static Color _pane(ColorScheme scheme) => scheme.brightness == Brightness.dark ? Colors.white : Colors.black;

  /// The fill of a glass panel that does not frost (over playing video, see
  /// [LookPanelBlur]): a dark see-through pane, so the picture still shows
  /// through and text on it reads over a bright frame. The other looks' fill
  /// is the same frosted or not.
  static Color unblurredFillFor(ButtonLook look, ColorScheme scheme) => switch (look) {
    ButtonLook.glass => Color.alphaBlend(
      _pane(scheme).withValues(alpha: 0.07),
      (scheme.brightness == Brightness.dark ? Colors.black : Colors.white).withValues(alpha: 0.66),
    ),
    _ => fillFor(look, scheme),
  };

  /// Glass's nearly solid pane, for what sits over the page without a blur
  /// behind it - the menus that cannot frost, the mini player bar while a
  /// video plays in it - so the words on it stay readable.
  static Color solidPaneFor(ColorScheme scheme) =>
      Color.alphaBlend(_pane(scheme).withValues(alpha: 0.08), scheme.surfaceContainer.withValues(alpha: 0.94));

  /// The style of a [MenuAnchor]'s or a [DropdownMenu]'s menu in the current
  /// look. Those menus are overlays of their own that cannot frost, so glass
  /// gets its pane without the blur: the dark see-through one over playing
  /// video ([overVideo]), the nearly solid one elsewhere, where nothing is
  /// blurred behind it to keep the words readable. Null in classic, which
  /// keeps the theme's menu.
  ///
  /// From [theme], not a context: such a menu may take the app's theme while
  /// its button is drawn in the picture's.
  static MenuStyle? anchorMenuStyle(ThemeData theme, {bool overVideo = false}) {
    final scheme = theme.colorScheme;
    final look = (theme.extension<ButtonLookData>() ?? ButtonLookData.forLook(ButtonLook.classic, scheme)).look;
    return switch (look) {
      ButtonLook.classic => null,
      ButtonLook.glass => MenuStyle(
        backgroundColor: WidgetStatePropertyAll(
          overVideo ? unblurredFillFor(look, scheme) : solidPaneFor(scheme),
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: hairlineFor(look, scheme)),
        ),
      ),
      ButtonLook.spotlight => MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(22))),
      ),
    };
  }

  /// The fill and shape of a Material popup menu in the current look, for
  /// [showLookMenu]'s classic and spotlight menus and the overlays that
  /// cannot frost ([anchorMenuStyle]): glass gets a nearly solid pane with
  /// the hairline (its [showLookMenu] menus are frosted [LookPanel]s
  /// instead). Null in classic, which keeps the theme's menu.
  static (Color?, ShapeBorder?) menuStyle(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = ButtonLookData.of(context).look;
    return switch (look) {
      ButtonLook.classic => (null, null),
      ButtonLook.glass => (
        solidPaneFor(scheme),
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: hairlineFor(look, scheme)),
      ),
      ButtonLook.spotlight => (
        scheme.surfaceContainer,
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = ButtonLookData.of(context);
    final look = data.look;
    final side = hairlineFor(look, scheme);
    final outline = shape?.call(side) ?? RoundedRectangleBorder(borderRadius: radius ?? radiusFor(look), side: side);
    final content = Padding(padding: padding, child: child);

    final frosted = look == ButtonLook.glass && blur && data.blur && LookPanelBlur.of(context);
    // Glass without its blur (over playing video, where a live blur is redone
    // every frame): a dark see-through pane with the hairline, so the picture
    // still shows through and text on it reads over a bright frame. The
    // menus' nearly solid surface read as a grey slab over the video.
    final fill = switch (look) {
      ButtonLook.classic => color ?? fillFor(look, scheme),
      ButtonLook.glass when !frosted => unblurredFillFor(look, scheme),
      _ => fillFor(look, scheme),
    };
    // A rounded rectangle (every panel but a custom shape) clips as one
    // rounded rect, the cheap clip; Material's antiAlias clip of a shape goes
    // through a path.
    final rounded = outline is RoundedRectangleBorder ? outline.borderRadius.resolve(Directionality.of(context)) : null;
    Widget panel = Material(
      color: fill,
      elevation: look == ButtonLook.classic ? elevation : 0,
      shadowColor: scheme.shadow,
      surfaceTintColor: Colors.transparent,
      shape: outline,
      clipBehavior: rounded == null ? Clip.antiAlias : Clip.none,
      child: rounded == null ? content : ClipRRect(borderRadius: rounded, child: content),
    );
    if (frosted) {
      // The blur sits under the see-through fill, clipped to the panel's
      // shape: nothing opaque may be painted between the two or the frost
      // is hidden. A rounded rectangle (every panel but a custom shape) is
      // clipped as one, far cheaper than a path. The boundary spares the UI
      // thread repainting the panel's content; the blur itself is redone
      // with every frame that changes under or in the panel, so a scrolling
      // list in a frosted sheet pays for it each frame.
      Widget filter = BackdropFilter.grouped(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: RepaintBoundary(child: panel),
      );
      // In a dialog, a sheet or a menu the page behind holds still: blurred
      // once and kept, rather than again with every frame the panel changes
      // (see [FrozenFrost]).
      if (FrozenFrost.appliesTo(context)) {
        filter = FrozenBackdrop(sigma: blurSigma, live: filter, child: RepaintBoundary(child: panel));
      }
      panel = rounded != null
          ? ClipRRect(borderRadius: rounded, child: filter)
          : ClipPath(
              clipper: ShapeBorderClipper(shape: outline, textDirection: Directionality.of(context)),
              child: filter,
            );
    }
    return panel;
  }
}

/// Whether the [LookPanel]s under it may frost what is behind them. The video
/// player puts `blur: false` round itself: a live blur over playing video is
/// redone every frame, so every dialog, sheet and menu opened from it takes
/// glass's pane without the blur instead.
///
/// An [InheritedTheme], so [showDialog], [showModalBottomSheet] and
/// [showLookMenu] carry it from where they were opened into what they open,
/// as they carry the player's own dark theme.
class LookPanelBlur extends InheritedTheme {
  const LookPanelBlur({required this.blur, required super.child, super.key});

  final bool blur;

  /// True unless a [LookPanelBlur] above [context] says no.
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LookPanelBlur>()?.blur ?? true;

  @override
  Widget wrap(BuildContext context, Widget child) => LookPanelBlur(blur: blur, child: child);

  @override
  bool updateShouldNotify(LookPanelBlur oldWidget) => blur != oldWidget.blur;
}

/// A [Dialog] whose surface is a [LookPanel], in every look, so every dialog
/// is the same surface as the sheets and panels.
class LookDialog extends StatelessWidget {
  const LookDialog({required this.child, this.insetPadding, this.constraints, this.color, super.key});

  final Widget child;
  final EdgeInsets? insetPadding;
  final BoxConstraints? constraints;

  /// The classic fill, for a dialog that asked for one of its own.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Hung off its control rather than in the middle of the screen: the
    // panel there is the surface, as wide as the opener asked.
    if (AnchoredSurfaceScope.of(context)) return AnchoredPanel(padding: EdgeInsets.zero, child: child);
    final look = ButtonLookData.of(context).look;
    return Dialog(
      insetPadding: insetPadding,
      constraints: constraints,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: LookPanel.radiusFor(look)),
      child: LookPanel(color: color, elevation: 6, child: child),
    );
  }
}

/// The header of a panel - a sheet, a side panel, a dialog with a close -
/// one row [height] tall: the [title] (and the quieter [subtitle] under it)
/// at the start, the [actions] and the [close] at the end, all on the one
/// line. The title starts where the rows under it put their words (the
/// row inset and its padding), so a panel's left edge is one line.
class LookPanelHeader extends StatelessWidget {
  const LookPanelHeader({
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.close,
    this.padding = defaultPadding,
    super.key,
  });

  /// The row's height.
  static const double height = 56;

  /// Round the row: the title at [titleInset], the close [endInset] from the
  /// panel's edge (its 40 px button then sits 22 px in, as the rows' end).
  static const double titleInset = 24;
  static const double endInset = 12;
  static const EdgeInsetsDirectional defaultPadding = EdgeInsetsDirectional.only(start: titleInset, end: endInset);

  final String title;
  final String? subtitle;

  /// Before the title: a small picture of what the panel is about.
  final Widget? leading;

  /// Before the close: the panel's own tools (refresh, help, clear).
  final List<Widget> actions;

  /// The close at the end of the line - a [LookCloseButton], or a
  /// television-only one - or nothing.
  final Widget? close;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final line = subtitle;
    return Padding(
      padding: padding,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: height),
        child: Row(
          spacing: 4,
          children: [
            if (leading != null) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: leading),
            Expanded(
              child: Semantics(
                header: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: LookPanel.titleStyle(context)),
                    if (line != null && line.isNotEmpty)
                      Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: LookPanel.subtitleStyle(context)),
                  ],
                ),
              ),
            ),
            ...actions,
            ?close,
          ],
        ),
      ),
    );
  }
}

/// An [AlertDialog] on a [LookPanel]: the same icon / title / content /
/// actions and paddings as Material's, on the one panel surface.
class LookAlertDialog extends StatelessWidget {
  const LookAlertDialog({
    this.icon,
    this.title,
    this.content,
    this.actions = const [],
    this.contentPadding,
    this.scrollable = false,
    this.contentScrolls = false,
    this.insetPadding,
    this.color,
    this.constraints = defaultConstraints,
    super.key,
  });

  /// How wide a dialog is: at least a phone's narrow column, at most a
  /// comfortable line of text.
  static const BoxConstraints defaultConstraints = BoxConstraints(minWidth: 280, maxWidth: 560);

  final Widget? icon;
  final Widget? title;
  final Widget? content;
  final List<Widget> actions;

  /// Round the content; null is Material's 24 at the sides and bottom (16
  /// under a title).
  final EdgeInsetsGeometry? contentPadding;

  /// Scroll the title and content together. Otherwise the title stays and
  /// the content scrolls under it once it is longer than the room left.
  final bool scrollable;

  /// The content scrolls itself (a list with its own scrollbar): it is given
  /// the room left under the title, bounded, and not wrapped in a scroll view
  /// of the dialog's - wrapped, a list lost its own scrolling and scrollbar.
  /// The dialog then takes its full [constraints] width.
  final bool contentScrolls;
  final EdgeInsets? insetPadding;
  final Color? color;

  /// The dialog's width range; [defaultConstraints] unless a dialog needs
  /// more room (a table, two columns).
  final BoxConstraints constraints;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasTitle = title != null;
    // By its control, the title a size down, as an [AnchoredPanel]'s.
    final anchored = AnchoredSurfaceScope.of(context);
    // One header for every dialog: the title at the start in the panels'
    // title type, a picture of what it is about before it on the same line.
    // An icon over a centred title, above a body that starts at the left,
    // gave a dialog two axes.
    final iconWidget = icon == null
        ? null
        : IconTheme.merge(
            data: IconThemeData(color: theme.colorScheme.onSurface, size: 24),
            child: icon!,
          );
    final Widget? titleWidget;
    if (!hasTitle && iconWidget == null) {
      titleWidget = null;
    } else {
      final heading = !hasTitle
          ? null
          : DefaultTextStyle(
              style: anchored ? AnchoredPanelHeader.titleStyle(context) : LookPanel.titleStyle(context),
              textAlign: TextAlign.start,
              child: title!,
            );
      titleWidget = Padding(
        padding: EdgeInsets.fromLTRB(24, anchored ? 16 : 24, 24, content == null ? 20 : 0),
        child: Row(
          spacing: 12,
          children: [
            ?iconWidget,
            if (heading != null) Flexible(child: heading),
          ],
        ),
      );
    }
    final contentWidget = content == null
        ? null
        : Padding(
            padding: contentPadding ?? EdgeInsets.fromLTRB(24, titleWidget != null ? 16 : 24, 24, 24),
            child: DefaultTextStyle(
              style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              child: content!,
            ),
          );
    final actionsWidget = actions.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                overflowAlignment: OverflowBarAlignment.end,
                children: actions,
              ),
            ),
          );

    final head = [?titleWidget];
    final List<Widget> body;
    if (contentScrolls) {
      body = [...head, if (contentWidget != null) Flexible(child: contentWidget)];
    } else if (scrollable) {
      body = [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [...head, ?contentWidget],
            ),
          ),
        ),
      ];
    } else {
      body = [...head, if (contentWidget != null) Flexible(child: SingleChildScrollView(child: contentWidget))];
    }
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [...body, ?actionsWidget],
    );
    return LookDialog(
      insetPadding: insetPadding,
      color: color,
      constraints: constraints,
      // A list cannot say how wide it is: one that scrolls itself takes the
      // dialog's width instead of its content's.
      child: contentScrolls ? column : IntrinsicWidth(child: column),
    );
  }
}
