import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/stroke_glyph.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/key_steering.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// The pieces every player surface is built from - the full player held
/// upright or on its side, the floating window, the bars, the cast remote -
/// so they look and behave as one player at different sizes.
///
/// The design is in chudder-lab/player-redesign/spec.md.

/// One colour for every control on the picture. A plain icon button takes
/// the theme's tinted grey (onSurfaceVariant) while the labelled buttons and
/// the numbers on the skips are onSurface, so one bar mixed two hues; here
/// every icon and icon button is onSurface, dimmed only when disabled. A
/// colour a button is given itself (a highlight) still wins.
///
/// Under a look other than classic the look's own icon-button colours are
/// kept - spotlight dims them at rest and lights them on focus, which a fixed
/// colour here would undo - and only the disabled dimming is added.
///
/// Everything under it is on the picture ([PlayerControlPlace]), so the
/// player's own buttons draw themselves for it.
class PlayerControlsTheme extends StatelessWidget {
  const PlayerControlsTheme({required this.child, super.key});

  final Widget child;

  // One derived theme per incoming theme: built fresh each time, it never
  // equalled the last one, so everything under it that reads the theme
  // rebuilt whenever this did - every playback tick in the next-up controls.
  static final _derived = Expando<ThemeData>('PlayerControlsTheme');

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _derived[Theme.of(context)] ??= _build(Theme.of(context)),
      // Over the playing picture: no panel opened from here frosts, as a
      // live blur over video is redone every frame.
      child: LookPanelBlur(blur: false, child: PlayerControlPlace(child: child)),
    );
  }

  static ThemeData _build(ThemeData theme) {
    final colour = theme.colorScheme.onSurface;
    final classic = (theme.extension<ButtonLookData>()?.look ?? ButtonLook.classic) == ButtonLook.classic;
    final style = theme.iconButtonTheme.style ?? const ButtonStyle();
    return theme.copyWith(
        iconTheme: theme.iconTheme.copyWith(color: colour),
        iconButtonTheme: IconButtonThemeData(
          style: style.copyWith(
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) return colour.withValues(alpha: 0.38);
              if (classic) return colour;
              return style.foregroundColor?.resolve(states) ?? colour;
            }),
          ),
        ),
      );
  }
}

/// A part of the player that keeps the mouse wheel for itself: the panel
/// under the picture, whose lists scroll. Without it the wheel at the end of
/// a list (where the list no longer takes it) fell through to the player's
/// wheel-for-volume. Claimed through the resolver, as the lists claim it.
class KeepWheel extends StatelessWidget {
  const KeepWheel({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
        },
        child: child,
      );
}

/// The app's own theme, kept under the dark one the player paints itself in,
/// for the parts of the player that are a page of the app rather than
/// controls on the picture: the panel under the video on a phone held upright.
/// In the light theme that panel is light, the picture and what is on it stay
/// dark.
class PlayerAppTheme extends InheritedWidget {
  const PlayerAppTheme({required this.theme, required super.child, super.key});

  final ThemeData theme;

  /// The theme outside the player, or the theme here when there is none.
  static ThemeData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerAppTheme>()?.theme ?? Theme.of(context);

  @override
  bool updateShouldNotify(PlayerAppTheme oldWidget) => theme != oldWidget.theme;
}

/// The name of what plays, which opens its page: the film goes on in the small
/// player. Under a mouse it says so by its cursor and a tooltip. Not a stop
/// for a remote, whose menu has "Show details": on a television leaving the
/// player stops the film. Null [onTap] is only the words.
class PlayerTitleLink extends StatelessWidget {
  const PlayerTitleLink({required this.onTap, required this.child, super.key});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return Tooltip(
      message: context.localized.showDetails,
      child: Semantics(
        button: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
        ),
      ),
    );
  }
}

/// Where a player control sits, for the look to draw it: on the picture or
/// on a panel ([overMedia]), and whether it is one of a group sharing one
/// glass capsule ([grouped], see [PlayerControlGroup]). Read by
/// [PlayerIconButton], [PlayerValueButton] and the buttons the player shares
/// with the app's chrome (cast, SyncPlay, full screen), which take the
/// player's drawing only under one of these.
class PlayerControlPlace extends InheritedWidget {
  const PlayerControlPlace({this.overMedia = true, this.grouped = false, required super.child, super.key});

  final bool overMedia;
  final bool grouped;

  static PlayerControlPlace? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerControlPlace>();

  static const PlayerControlPlace _none = PlayerControlPlace(child: SizedBox.shrink());

  static PlayerControlPlace of(BuildContext context) => maybeOf(context) ?? _none;

  @override
  bool updateShouldNotify(PlayerControlPlace oldWidget) =>
      oldWidget.overMedia != overMedia || oldWidget.grouped != grouped;
}

/// A player control's role in the look: glass gives every control on the
/// player a frosted capsule of its own, except those sharing a group's; the
/// other looks keep them bare.
LookRole playerControlRole(BuildContext context, {bool? grouped}) {
  final look = ButtonLookData.of(context);
  final inGroup = grouped ?? PlayerControlPlace.of(context).grouped;
  return look.look == ButtonLook.glass && !inGroup ? LookRole.secondary : LookRole.plain;
}

/// Whether the control here gets a glass capsule of its own.
bool playerControlCapsule(BuildContext context, {bool? grouped}) =>
    playerControlRole(context, grouped: grouped) == LookRole.secondary;

/// The side of a player icon button for an [iconSize] glyph. Bare (classic,
/// spotlight, inside glass's transport capsule) it is the box an [IconButton]
/// gives it; a capsule of its own gets more air round the glyph - sat tight on
/// it, the frosted capsule read as cramped.
double playerIconSide(BuildContext context, double iconSize) =>
    playerControlCapsule(context) ? math.max(44.0, iconSize + 20) : math.max(40.0, iconSize + 16);

/// The room between two neighbouring player controls in a row. Bare controls
/// keep the room their boxes already leave round the glyph ([bare]); glass's
/// capsules must not touch, so every row of them is spaced the same.
double playerControlGap(BuildContext context, [double bare = 0]) => playerControlCapsule(context) ? 8 : bare;

/// The content colour of a player control on the picture: white in glass
/// (its capsule is see-through), white a little dimmed in spotlight until it
/// is landed on. Null leaves it to the look.
Color? playerControlContent(BuildContext context, {required bool overMedia}) {
  if (!overMedia) return null;
  return switch (ButtonLookData.of(context).look) {
    ButtonLook.classic => null,
    ButtonLook.glass => Colors.white,
    ButtonLook.spotlight => Colors.white.withValues(alpha: 0.78),
  };
}

/// An icon button of the player's: the transport (previous, the skips, next),
/// the top bar's minimize, cast and stop, the bar's episodes, queue, more and
/// full screen. Drawn by the look - bare in classic and spotlight, its own
/// frosted capsule in glass - and the same size an [IconButton] of
/// [iconSize] is, so the bars keep their measure.
class PlayerIconButton extends StatelessWidget {
  const PlayerIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.iconSize = 24,
    this.focusNode,
    this.autofocus = false,
    this.overMedia,
    this.content,
    super.key,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double iconSize;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Left out, it is where its [PlayerControlPlace] says.
  final bool? overMedia;

  /// A colour of its own that means something (cast while connected).
  final Color? content;

  @override
  Widget build(BuildContext context) {
    final onPicture = overMedia ?? PlayerControlPlace.of(context).overMedia;
    final side = playerIconSide(context, iconSize);
    Widget button = LookButton(
      role: playerControlRole(context),
      overMedia: onPicture,
      content: content ?? playerControlContent(context, overMedia: onPicture),
      width: side,
      height: side,
      padding: EdgeInsets.zero,
      focusNode: focusNode,
      autofocus: autofocus,
      onTap: onPressed,
      tooltip: tooltip,
      child: IconTheme.merge(data: IconThemeData(size: iconSize), child: icon),
    );
    // With nothing to do it is dimmed and no stop for a remote, as an
    // IconButton is - the look's button does both.
    return button;
  }
}

/// The player's transport in glass: previous, the skips, play and next in
/// one frosted capsule over the picture, the controls inside it bare. In the
/// other looks it is only the row.
class PlayerControlGroup extends StatelessWidget {
  const PlayerControlGroup({required this.children, this.spacing = 0, super.key});

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    // One control is not a group: play on its own (a phone has no skips, and
    // nothing to step to) took a capsule that only drew a ring round it.
    if (children.length == 1) return children.single;
    final look = ButtonLookData.of(context);
    final glass = look.look == ButtonLook.glass;
    final row = PlayerControlPlace(
      overMedia: PlayerControlPlace.of(context).overMedia,
      grouped: glass,
      // In the capsule every control is the same distance from the next,
      // whatever room the bare row gave them.
      child: Row(mainAxisSize: MainAxisSize.min, spacing: glass ? 6 : spacing, children: children),
    );
    if (!glass) return row;
    const radius = BorderRadius.all(Radius.circular(999));
    final overMedia = PlayerControlPlace.of(context).overMedia;
    Widget pane = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // Frosted without a live blur: a dark tint under the white reads as
        // glass over the picture. A blur over video is redone every frame,
        // and the player lagged with one behind every control. Over the
        // app's own surface (a bar, the cast remote) it is the look's fill,
        // as the capsules beside it are.
        color: overMedia
            ? Color.alphaBlend(Colors.white.withValues(alpha: 0.10), Colors.black.withValues(alpha: 0.30))
            : look.secondaryFill,
        border: Border.all(
          color: overMedia ? Colors.white.withValues(alpha: 0.16) : look.secondaryBorder ?? Colors.transparent,
        ),
      ),
      child: const SizedBox.expand(),
    );
    // The capsule behind, not round: the focused control grows and glows a
    // little past its edge, and a clip would cut that off.
    return Stack(
      children: [
        Positioned.fill(child: pane),
        Padding(padding: const EdgeInsets.all(6), child: row),
      ],
    );
  }
}

/// The play/pause button: a near-white circle with a dark glyph, the Chudder
/// wedge to play and the Iconsax pause to pause. It reads on any picture,
/// bright or dark, and carries no spinner ring: what is in progress is said
/// elsewhere (the SyncPlay button, the buffering state of the picture).
/// While playback is [loading] - opening, set up, or stalled (see
/// playbackLoadingProvider) - the glyph is a spinner: neither play nor pause
/// says what is going on then. It still takes a press as play/pause. What
/// plays has PlaybackPlayButton, which reads both.
class PlayerPlayButton extends StatefulWidget {
  const PlayerPlayButton({
    required this.playing,
    required this.onPressed,
    this.loading = false,
    this.size = 48,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final bool playing;

  /// Playback waits rather than plays (see playbackLoadingProvider).
  final bool loading;
  final VoidCallback? onPressed;

  /// The circle's diameter. The glyph is two thirds of it.
  final double size;
  final FocusNode? focusNode;
  final bool autofocus;

  static const Color circle = Color(0xFFF3EDF7);
  static const Color glyph = Color(0xFF1D1B20);

  /// Glass's play button, being tried two ways: the white disc ('white'), or
  /// the Chudder glyph in white on the glass pane every other control on the
  /// picture has ('pane'). Chosen at build time while it is being decided.
  static const String glassStyle = String.fromEnvironment('CHUDDER_GLASS_PLAY', defaultValue: 'white');

  @override
  State<PlayerPlayButton> createState() => _PlayerPlayButtonState();
}

class _PlayerPlayButtonState extends State<PlayerPlayButton> {
  FocusNode? _own;
  FocusNode get _node => widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'PlayerPlayButton'));

  /// Whether the remote is on it: the disc is light in every look already, so
  /// the look's own mark (a ring on its edge, spotlight's light fill) hardly
  /// changed it. It takes a ring of its own outside the disc as well.
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocus);
    KeySteering.listenable.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(PlayerPlayButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.focusNode ?? _own;
    if (old != _node) {
      old?.removeListener(_onFocus);
      _node.addListener(_onFocus);
      _onFocus();
    }
  }

  @override
  void dispose() {
    _node.removeListener(_onFocus);
    KeySteering.listenable.removeListener(_onFocus);
    _own?.dispose();
    super.dispose();
  }

  void _onFocus() {
    final focused = _node.hasFocus && KeySteering.active;
    if (focused != _focused && mounted) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final glyphSize = size * 2 / 3;
    final spinner = widget.loading;
    final look = ButtonLookData.of(context);
    // The same light circle in every look - glass's a little see-through, at
    // rest a step below its white, lit to white on focus as glass's main
    // button is - so it is the one thing on the bar that never changes; how
    // it is marked when landed on is the look's.
    final glass = look.look == ButtonLook.glass;
    final pane = glass && PlayerPlayButton.glassStyle == 'pane';
    final shadow = pane
        ? const BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 4))
        : glass
        ? const BoxShadow(color: Color(0x59000000), blurRadius: 22, offset: Offset(0, 6))
        : const BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 2));
    final ring = switch (look.look) {
      ButtonLook.classic => look.ringColor,
      ButtonLook.glass => Colors.white,
      // Spotlight's lit fill is the disc's own colour: the accent says it.
      ButtonLook.spotlight => Theme.of(context).colorScheme.primary,
    };
    Widget button = LookButton(
      role: LookRole.primary,
      radius: BorderRadius.circular(size / 2),
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      fill: pane
          ? Color.alphaBlend(Colors.white.withValues(alpha: _focused ? 0.24 : 0.12), Colors.black.withValues(alpha: 0.30))
          : glass
          ? Colors.white.withValues(alpha: _focused ? 1 : 0.86)
          : PlayerPlayButton.circle,
      content: pane ? Colors.white : PlayerPlayButton.glyph,
      border: pane ? Colors.white.withValues(alpha: 0.18) : null,
      focusNode: _node,
      autofocus: widget.autofocus,
      onTap: widget.onPressed,
      child: spinner
          ? LookSpinner(size: glyphSize * 0.75, color: pane ? Colors.white : PlayerPlayButton.glyph)
          : widget.playing
          ? Icon(IconsaxPlusBold.pause, size: glyphSize)
          : ChudderPlayIcon(size: glyphSize),
    );
    return Tooltip(
      message: spinner
          ? context.localized.loading
          : widget.playing
          ? context.localized.playerPause
          : context.localized.playerPlay,
      child: Semantics(
        button: true,
        enabled: widget.onPressed != null,
        child: CustomPaint(
          // Outside the disc and as far round it as the disc grows when
          // focused, so the look's own grow never covers it.
          foregroundPainter: _focused ? _OuterRing(color: ring, grow: look.focusScale, glow: glass) : null,
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [shadow]),
            child: button,
          ),
        ),
      ),
    );
  }
}

/// The play disc's focus ring: a ring a little outside the circle.
class _OuterRing extends CustomPainter {
  const _OuterRing({required this.color, required this.grow, required this.glow});

  final Color color;
  final double grow;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.shortestSide / 2 * grow + 3.5;
    if (glow) {
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = color.withValues(alpha: 0.28)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_OuterRing old) => old.color != color || old.grow != grow || old.glow != glow;
}

/// A button that shows a setting by its icon and current value, with nothing
/// behind it: subtitles "Off", audio "English", quality "Auto", speed "1×".
///
/// [stacked] puts the value under the icon (the row under the picture when a
/// phone is held upright); otherwise it sits beside it. Without a [value] it
/// is the icon alone - and stacked, it keeps the room the value would take so
/// its icon lines up with the others in the row.
class PlayerValueButton extends StatelessWidget {
  const PlayerValueButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.value,
    this.stacked = false,
    this.focusNode,
    this.autofocus = false,
    this.overMedia,
    super.key,
  });

  final Widget icon;

  /// What the button is, for the tooltip and screen readers.
  final String label;
  final String? value;
  final VoidCallback? onPressed;
  final bool stacked;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Left out, it is where its [PlayerControlPlace] says - except stacked,
  /// which is always the panel under the picture.
  final bool? overMedia;

  /// How wide one lying down (not [stacked]) lays out here with [value]:
  /// for a row that decides what it has room for before it is laid out.
  /// Kept beside [build], whose padding and gaps it repeats.
  static double widthFor(BuildContext context, {String? value}) {
    final capsule = playerControlCapsule(context);
    if (value == null) return capsule ? playerIconSide(context, 24) : 11 * 2 + 24;
    final style = (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(fontWeight: FontWeight.w500);
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout(maxWidth: 160);
    final text = painter.width.ceilToDouble();
    painter.dispose();
    return (capsule ? 14 : 10) * 2 + 24 + 7 + text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = value;
    final onPicture = overMedia ?? (!stacked && PlayerControlPlace.of(context).overMedia);
    // The label takes the button's colour from the look (dark on a lit
    // spotlight button), so only its size and weight are set here.
    final small = theme.textTheme.labelSmall;
    final capsule = playerControlCapsule(context);
    // Glass's own capsule: the icon alone is as square as an icon button's,
    // with words it has room either side; bare, the sizes it always had.
    final double? width = capsule && !stacked && shown == null ? playerIconSide(context, 24) : null;
    final padding = switch ((capsule, stacked)) {
      (true, true) => const EdgeInsets.symmetric(horizontal: 6),
      (true, false) => shown == null ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 14),
      (false, true) => const EdgeInsets.symmetric(horizontal: 6),
      (false, false) => EdgeInsets.symmetric(horizontal: shown == null ? 11 : 10),
    };
    final content = stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTheme.merge(data: const IconThemeData(size: 22), child: icon),
              const SizedBox(height: 4),
              Text(
                shown ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: small?.fontSize,
                  height: small?.height,
                  letterSpacing: small?.letterSpacing,
                  fontWeight: small?.fontWeight,
                ),
              ),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconTheme.merge(data: const IconThemeData(size: 24), child: icon),
              if (shown != null) ...[
                const SizedBox(width: 7),
                // Capped rather than Flexible: the row it sits in may scroll
                // sideways, where there is no width to flex into.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ],
          );
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: shown == null ? label : '$label: $shown',
        excludeSemantics: true,
        // The look's button shape, as every icon button has; hover is a wash
        // and the ring (or glow, or light) is the remote's alone.
        child: LookButton(
          role: playerControlRole(context),
          overMedia: onPicture,
          content: playerControlContent(context, overMedia: onPicture),
          focusNode: focusNode,
          autofocus: autofocus,
          onTap: onPressed,
          height: stacked ? 58 : 44,
          width: width,
          padding: padding,
          child: content,
        ),
      ),
    );
  }
}

/// Glyphs the Iconsax set has no good match for, drawn on its 24 px grid with
/// its stroke so they sit among the others.
class PlayerGlyph extends StatelessWidget {
  const PlayerGlyph._(this._path, {this.size});

  /// A stack of episode cards, a play mark on the front one.
  const PlayerGlyph.episodes({double? size})
      : this._('M7 3h10M5 6.5h14M4 10h16a1 1 0 011 1v9a1 1 0 01-1 1H4a1 1 0 01-1-1v-9a1 1 0 011-1zM10.5 13v5l4-2.5z',
            size: size);

  /// A list with a play mark: what plays next.
  const PlayerGlyph.queue({double? size}) : this._('M3 6h13M3 11h13M3 16h8M15 14v7l6-3.5z', size: size);

  /// More options: three dots in the set's stroke. Iconsax's own are three
  /// rings packed tight, which read as a bolder, brighter mark than every
  /// other icon on the bar.
  const PlayerGlyph.more({double? size})
      : this._('M4 12a1 1 0 102 0a1 1 0 10-2 0M11 12a1 1 0 102 0a1 1 0 10-2 0M18 12a1 1 0 102 0a1 1 0 10-2 0',
            size: size);

  final String _path;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final dimension = size ?? iconTheme.size ?? 24;
    // The colour's strength as well as its hue: a dimmed control's glyph is
    // as dim as the icons beside it.
    final colour = iconTheme.color ?? Theme.of(context).colorScheme.onSurface;
    return StrokeGlyph(_path, size: dimension, color: colour);
  }
}

/// How a quick choice opens from the player.
enum PlayerChoiceStyle {
  /// Up from the bottom: a phone held upright, or any window too narrow for
  /// the rest.
  bottomSheet,

  /// The episodes panel's frame, in from the side.
  sidePanel,

  /// A small menu right above the button that opened it: on a desk, where the
  /// pointer already is.
  anchored,
}

/// Which way a choice opens here. [long] lists (episodes, queue, SyncPlay)
/// never shrink to a menu by their button.
PlayerChoiceStyle playerChoiceStyle(BuildContext context, {bool long = false, bool anchored = true}) {
  final size = MediaQuery.sizeOf(context);
  final input = AdaptiveLayout.inputDeviceOf(context);
  if (size.width < 640) return PlayerChoiceStyle.bottomSheet;
  if (input == InputDevice.dPad) return PlayerChoiceStyle.sidePanel;
  if (size.height > size.width) return PlayerChoiceStyle.bottomSheet;
  if (long || !anchored || input != InputDevice.pointer) return PlayerChoiceStyle.sidePanel;
  return PlayerChoiceStyle.anchored;
}

/// Opens [builder] as the player opens every quick choice - see
/// [playerChoiceStyle]. [anchorKey] is the button it came from, for the menu
/// by its button on a desk; without one it falls back to the side panel.
Future<void> showPlayerChoice(
  BuildContext context, {
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
  GlobalKey? anchorKey,
  bool long = false,
  double menuWidth = 340,
  List<Widget> headerActions = const [],
  Widget? headerLeading,
}) {
  final anchorBox = anchorKey?.currentContext?.findRenderObject();
  final style = playerChoiceStyle(context, long: long, anchored: anchorBox is RenderBox && anchorBox.attached);
  final header = PlayerSidePanelHeader(
    title: title,
    subtitle: subtitle ?? '',
    trailing: headerActions.isEmpty ? null : Row(mainAxisSize: MainAxisSize.min, children: headerActions),
    leading: headerLeading,
  );

  switch (style) {
    case PlayerChoiceStyle.sidePanel:
      return showPlayerSidePanel(
        context,
        builder: (context) => PlayerSidePanel(header: header, child: Builder(builder: builder)),
      );
    case PlayerChoiceStyle.bottomSheet:
      // The app's one sheet, the header and the list under its handle.
      return showLookModalBottomSheet<void>(
        context: context,
        builder: (sheetContext) => LookSheet(
          title: title,
          subtitle: subtitle,
          actions: headerActions,
          child: Builder(builder: builder),
        ),
      );
    case PlayerChoiceStyle.anchored:
      // Above its button on the bar at the foot of the picture, as every
      // panel hangs off its control ([showAnchoredSurface]).
      return showAnchoredSurface<void>(
        context: context,
        anchor: SurfaceAnchor.rectOf(anchorKey!.currentContext)!,
        width: menuWidth,
        maxHeight: double.infinity,
        prefer: AnchoredSide.above,
        builder: (context) => _ChoiceMenu(header: header, child: Builder(builder: builder)),
      );
  }
}

/// The player's quick choice by its button: the side panel's header over a
/// rule, on the panel every anchored surface has - without its blur, which
/// over playing video is redone every frame (the player says so through
/// [LookPanelBlur]).
class _ChoiceMenu extends StatelessWidget {
  const _ChoiceMenu({required this.header, required this.child});

  final Widget header;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnchoredPanel(
      padding: EdgeInsets.zero,
      header: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Divider(height: 1, color: colors.onSurface.withValues(alpha: 0.08)),
        ],
      ),
      child: child,
    );
  }
}

/// Inside a [LookButton]: whether the look has lit it - spotlight's focus, a
/// near-white fill with dark content - when the words and marks in it must
/// take the button's colour rather than a quieter or brighter one of their
/// own, or they are light on light.
bool lookButtonLit(BuildContext context) {
  final look = ButtonLookData.of(context);
  return look.focusMark == FocusMark.light && DefaultTextStyle.of(context).style.color == look.focusContent;
}

/// A tile in the more-options grid: icon, what it is, and its value. Tinted
/// when the setting is off its default.
class PlayerQuickTile extends StatelessWidget {
  const PlayerQuickTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.onTap,
    this.changed = false,
    this.autofocus = false,
    this.caption,
    super.key,
  });

  final Widget icon;
  final String value;

  /// What the tile is, for the tooltip and screen readers.
  final String label;

  /// The tile's caption over its value, when shorter than [label] ("Quality"
  /// for "Quality options").
  final String? caption;
  final VoidCallback onTap;
  final bool changed;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final look = ButtonLookData.of(context);
    // Off its default it is marked the look's way: tinted in classic, solid
    // white in glass, the accent's colour in spotlight.
    final (Color? fill, Color? content, bool selected) = switch (look.look) {
      ButtonLook.classic => (
          changed ? colors.primary.withValues(alpha: 0.18) : colors.surfaceContainerHighest,
          changed ? colors.primary : colors.onSurface,
          false,
        ),
      ButtonLook.glass => (null, null, changed),
      ButtonLook.spotlight => (null, changed ? colors.primary : null, false),
    };
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: '$label: $value',
        excludeSemantics: true,
        child: LookButton(
          role: LookRole.tile,
          selected: selected,
          fill: fill,
          content: content,
          onTap: onTap,
          autofocus: autofocus,
          height: 80,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          // What the tile is over what it is set to: a bare "Off" said
          // nothing about what was off. The caption takes the button's own
          // colour, quieter, so it stays dark on spotlight's lit fill.
          child: Builder(
            builder: (context) {
              final ink = DefaultTextStyle.of(context).style.color;
              return Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 3,
                children: [
                  IconTheme.merge(data: const IconThemeData(size: 20), child: icon),
                  const SizedBox(height: 1),
                  Text(caption ?? label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: ink?.withValues(alpha: (ink.a * 0.72).clamp(0.0, 1.0)),
                      )),
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.2,
                        letterSpacing: theme.textTheme.labelMedium?.letterSpacing,
                        fontWeight: FontWeight.w600,
                      )),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
