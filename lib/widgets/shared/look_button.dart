
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/key_steering.dart';

/// Where a [LookRole.segment] sits in its row, for its outer corners.
enum SegmentPosition { only, first, middle, last }

/// A button drawn the way the chosen [ButtonLook] draws its [role]: fill,
/// corners, the wash on hover, and the focus mark - a ring, a glow, or the
/// control lit up. Everything a remote needs (long-press by key, the page
/// scrolling to it, the selection remembered) comes from [FocusButton]
/// underneath; this only paints.
///
/// The content is given its colour through [IconTheme] and
/// [DefaultTextStyle], so icons and text inside take it without being told.
class LookButton extends StatefulWidget {
  const LookButton({
    required this.role,
    required this.child,
    this.icon,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.selected = false,
    this.focusNode,
    this.autofocus = false,
    this.onFocusChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.height = 40,
    this.width,
    this.minWidth,
    this.radius,
    this.position = SegmentPosition.only,
    this.overMedia = false,
    this.fill,
    this.content,
    this.tooltip,
    this.border,
    this.forceFocused = false,
    this.ownFocusLook = false,
    this.focusScale,
    this.frame = false,
    this.hovered = false,
    this.toggled,
    this.checked,
    this.inMutuallyExclusiveGroup = false,
    super.key,
  });

  /// The state a screen reader announces for a row that is a switch
  /// ([toggled]), a checkbox or one of a set ([checked], with
  /// [inMutuallyExclusiveGroup] for the set) - the marks that show it are
  /// pictures, kept out of the reader's way. Null: not that kind of control.
  final bool? toggled;
  final bool? checked;
  final bool inMutuallyExclusiveGroup;

  final LookRole role;
  final Widget child;

  /// An icon before [child], at the size and gap every button with an icon
  /// has ([iconSize], [iconGap]).
  final Widget? icon;

  /// The caller draws the selection itself, in [fill] and [content]: no ring
  /// or glow over it and no wash, only the lift under it and the growth.
  /// For a button whose selected state is a different button altogether -
  /// the play button turned over in Classic, frosted to white in Glass.
  final bool ownFocusLook;

  /// How much it grows while selected, in place of the look's.
  final double? focusScale;

  /// Only the look round a control inside that takes the selection and the
  /// pointer itself ([LookFieldRow]): drawn at full strength, never a stop,
  /// a press or a button to a screen reader of its own, and marked by
  /// [forceFocused] and [hovered] as its owner says.
  final bool frame;

  /// Under the mouse, for a [frame]; a button hears its own hover.
  final bool hovered;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final void Function(TapDownDetails details)? onSecondaryTapDown;
  final bool selected;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<bool>? onFocusChanged;
  final EdgeInsetsGeometry padding;

  /// Null hugs the content.
  final double? height;
  final double? width;
  final double? minWidth;

  /// Overrides the look's corners for this role.
  final BorderRadius? radius;
  final SegmentPosition position;

  /// Sits on a picture (the player, a banner): plain controls keep white
  /// content, and glass may frost what is behind.
  final bool overMedia;

  /// A fill of the caller's own at rest, for a control whose colour means
  /// something (a changed setting's tint).
  final Color? fill;
  final Color? content;
  final String? tooltip;

  /// A hairline of the caller's own round the button, in every look (a card
  /// that has always had one); the look's own border wins in glass.
  final Color? border;

  /// Drawn as if focused whatever holds the selection: the play button out
  /// on a television banner, which the page marks as the one to press.
  final bool forceFocused;

  /// The icon in a button with [icon], and the gap after it.
  static const double iconSize = 18;
  static const double iconGap = 8;

  /// An icon and a label laid out as a button lays them out: the icon at
  /// [iconSize], [iconGap], the label taking what is left.
  static Widget iconAndLabel({required Widget icon, required Widget label}) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: iconGap,
    children: [
      IconTheme.merge(data: const IconThemeData(size: iconSize), child: icon),
      Flexible(child: label),
    ],
  );

  @override
  State<LookButton> createState() => _LookButtonState();
}

class _LookButtonState extends State<LookButton> {
  bool _hovered = false;
  bool _focused = false;

  void _hover(bool value) {
    if (value != _hovered) setState(() => _hovered = value);
  }

  void _focus(bool value) {
    widget.onFocusChanged?.call(value);
    if (value != _focused) setState(() => _focused = value);
    // Opened onto this one - the chosen subtitle, the setting's value - it is
    // brought into view: autofocus does not scroll, and a choice far down a
    // list had the selection on it out of sight.
    if (value && widget.autofocus && !_revealed) {
      _revealed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || Scrollable.maybeOf(context) == null) return;
        Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
  }

  /// Whether this has been brought into view for its autofocus already.
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    _steering = KeySteering.listenable..addListener(_onSteering);
  }

  late final ValueListenable<bool> _steering;

  @override
  void dispose() {
    _steering.removeListener(_onSteering);
    super.dispose();
  }

  void _onSteering() {
    if (_focused && mounted) setState(() {});
  }

  bool _enabled(LookButton button) =>
      button.onTap != null || button.onLongPress != null || button.onSecondaryTapDown != null;

  @override
  void didUpdateWidget(LookButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Disabled, the button leaves the focus tree without being told it lost
    // the focus: forget it, or it went on wearing its mark - two buttons lit -
    // once the remote had moved on and it came back.
    if (_enabled(oldWidget) && !_enabled(widget)) {
      _focused = false;
      _hovered = false;
    }
  }

  BorderRadius _radius(ButtonLookData look) {
    final given = widget.radius;
    if (given != null) return given;
    if (widget.role != LookRole.segment) return look.radiusFor(widget.role);
    // One pill for the whole row: the ends round, the joins nearly square,
    // the chosen one filling its own segment the same shape - not a stadium
    // of its own cut into the square ones beside it. A row of segments meets
    // flush (ExpressiveButtonGroup) so it reads as one track.
    const outer = Radius.circular(999);
    const inner = Radius.circular(4);
    return switch (widget.position) {
      SegmentPosition.only => const BorderRadius.all(outer),
      SegmentPosition.first => const BorderRadius.horizontal(left: outer, right: inner),
      SegmentPosition.middle => const BorderRadius.all(inner),
      SegmentPosition.last => const BorderRadius.horizontal(left: inner, right: outer),
    };
  }

  /// Fill and content at rest, before hover or focus.
  (Color fill, Color content, Color? border) _rest(ButtonLookData look, ColorScheme scheme) {
    final ink = widget.overMedia ? Colors.white : look.restContent;
    final (Color fill, Color content, Color? border) base = switch (widget.role) {
      LookRole.primary => (look.primaryFill, look.primaryContent, null),
      LookRole.secondary || LookRole.tile => (look.secondaryFill, look.secondaryContent, look.secondaryBorder),
      LookRole.chip || LookRole.segment =>
        widget.selected
            // Glass's chosen pane is translucent: a light outline sets it
            // apart from the ones beside it, which have only the hairline.
            ? (
                look.selectedFill,
                look.selectedContent,
                look.look == ButtonLook.glass ? look.ringColor.withValues(alpha: 0.55) : null,
              )
            : (look.secondaryFill, look.secondaryContent, look.secondaryBorder),
      LookRole.row => widget.selected ? (look.rowSelectedFill, look.rowSelectedContent, null) : (Colors.transparent, ink, null),
      LookRole.nav => widget.selected ? look.navSelected(scheme) : (Colors.transparent, ink, null),
      LookRole.danger => (look.dangerFill, look.dangerContent, null),
      LookRole.plain => (Colors.transparent, ink, null),
    };
    if (widget.role == LookRole.tile && widget.selected) return (look.selectedFill, look.selectedContent, null);
    // On a picture in a light theme, a see-through control keeps the dark
    // theme's ink and pane: the light theme's dark ink on a dark tint over
    // dark artwork could not be read. A picture is the same in either theme.
    if (widget.overMedia && scheme.brightness == Brightness.light && base.$1.a < 0.5 && base.$2 != Colors.white) {
      final glass = look.look == ButtonLook.glass;
      return (
        widget.fill ?? (glass ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.42)),
        widget.content ?? Colors.white,
        widget.border ?? (glass ? Colors.white.withValues(alpha: 0.18) : null),
      );
    }
    // A caller's own fill (a selected or coloured control) drops the look's
    // hairline: glass drew it round solid white buttons.
    final border = widget.border ?? (widget.fill != null && widget.fill!.a > 0.5 ? null : base.$3);
    return (widget.fill ?? base.$1, widget.content ?? base.$2, border);
  }

  // Focus is marked for a remote or a keyboard only, as Material marks it. A
  // touch leaves the selection on what it opened - a menu hands it back to
  // its button on closing - and the ⋯ that had been tapped stayed lit white;
  // and a phone's volume key is no remote (see [KeySteering]).
  bool get _marked => (_focused && _steering.value) || widget.forceFocused;

  bool get _isHovered => widget.frame ? widget.hovered : _hovered;

  bool get _isRow => widget.role == LookRole.row || widget.role == LookRole.nav;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = ButtonLookData.of(context);
    final radius = _radius(look);
    var (fill, content, border) = _rest(look, theme.colorScheme);
    // A value box on a lit row (a setting's value in spotlight, the row
    // focused) turns over: the row's dark ink as its fill, the row's light as
    // its words. In its own colours it was light on light and the value
    // vanished.
    if (widget.role == LookRole.secondary &&
        widget.fill == null &&
        widget.content == null &&
        !_marked &&
        look.isLitInk(DefaultTextStyle.of(context).style.color)) {
      fill = look.focusContent;
      content = look.focusFill;
      border = null;
    }
    // A filled action with nothing to do goes quiet - the look's resting pane
    // with faint words - instead of a see-through copy of its accent, which
    // read as half enabled.
    final enabled = widget.frame || _enabled(widget);
    final quietWhenDisabled = !enabled && (widget.role == LookRole.primary || widget.role == LookRole.danger);
    if (quietWhenDisabled) {
      fill = look.secondaryFill;
      content = look.restContent.withValues(alpha: look.restContent.a * 0.42);
      border = look.secondaryBorder;
    }

    final lit = _marked && look.focusMark == FocusMark.light;
    if (lit && widget.role == LookRole.danger) {
      // Lit, a destructive button stays red - brighter, raised - so the
      // moment before pressing it does not read as a harmless white button.
      fill = Color.alphaBlend(Colors.white.withValues(alpha: 0.14), look.dangerFill);
      content = look.dangerContent;
      border = null;
    } else if (lit) {
      fill = look.focusFill;
      content = look.focusContent;
      border = null;
    } else if (_marked && look.focusMark == FocusMark.glow && _isRow && widget.fill == null && !widget.ownFocusLook) {
      // A row under the glow: the look's focus pane, as everywhere it is
      // marked, but never stronger than the chosen pane (the light theme's
      // is fainter) - a focused row read as more chosen than the open page.
      // A chosen row keeps its own fill, the glow in place of its outline.
      // A row given a fill of its own (a tint that means something: the
      // item being moved, the line being sung) keeps it.
      if (widget.selected) {
        border = null;
      } else {
        fill = look.focusFill.a > look.selectedFill.a ? look.selectedFill : look.focusFill;
      }
    } else if (_marked && look.focusMark == FocusMark.glow && !widget.selected && !_isRow && !widget.ownFocusLook) {
      // A control that is not a row takes a wash under the glow ring; a
      // chosen one does not, as the wash on top of a chosen pane added up to
      // an opaque grey slab and it read as neither chosen nor focused.
      fill = Color.alphaBlend(look.focusFill, fill);
    }
    // Glass's main button rests a step below pure white and lights to it on
    // focus: solid white both ways, focus on it barely showed.
    if (look.look == ButtonLook.glass && widget.role == LookRole.primary && widget.fill == null && !_marked) {
      fill = Color.alphaBlend(Colors.black.withValues(alpha: 0.12), fill);
    }
    // Spotlight brings a dimmed control up to full strength under the mouse.
    if (_isHovered && !lit && look.look == ButtonLook.spotlight && fill.a < 0.5) {
      content = content.withValues(alpha: 1);
    }
    // Glass over a picture: a dark tint under the see-through white, so it
    // reads as frosted without a live blur (redone every frame over video).
    if (look.look == ButtonLook.glass && widget.overMedia && fill.a > 0 && fill.a < 0.5) {
      fill = Color.alphaBlend(fill, Colors.black.withValues(alpha: 0.30));
    }
    // On a light fill (the play circle, a selected white chip) a light wash
    // would not show: there it is the content's own colour.
    final hoverColor = fill.computeLuminance() > 0.5 && fill.a > 0.5
        ? content.withValues(alpha: look.hoverWash.a)
        : look.hoverWash;
    final wash = _isHovered && !lit ? hoverColor : Colors.transparent;
    final lightFill = fill.a > 0.5 && fill.computeLuminance() > 0.5;
    final solidFill = fill.a > 0.5;
    final lightRing = look.ringColor.computeLuminance() > 0.5;

    // A frame gives what is in it only its colour: the words there keep
    // their own styles, as they did before the row was marked.
    final textStyle = widget.frame
        ? TextStyle(color: content)
        : (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
            color: content,
            fontWeight: widget.role == LookRole.primary || widget.selected ? FontWeight.w600 : FontWeight.w500,
          );

    // Only the colours animate. Size and padding follow the layout at once:
    // animated, a button whose size tracks the window (the floating player's)
    // trailed every resize frame by 160 ms and re-laid its row out each time.
    Widget body = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      decoration: BoxDecoration(borderRadius: radius, color: Color.alphaBlend(wash, fill)),
      // The hairline is painted over the button, not part of its box: a border
      // in the decoration adds to the padding, so a chip with one was 2 px
      // bigger than the same chip selected, and a row of them jumped.
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: border ?? Colors.transparent, width: 1),
      ),
      child: Padding(
        padding: widget.padding,
        child: IconTheme.merge(
          data: IconThemeData(color: content),
          child: DefaultTextStyle.merge(
            style: textStyle,
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: widget.icon == null
                  ? widget.child
                  : LookButton.iconAndLabel(icon: widget.icon!, label: widget.child),
            ),
          ),
        ),
      ),
    );
    body = Container(
      height: widget.height,
      width: widget.width,
      constraints: widget.minWidth == null ? null : BoxConstraints(minWidth: widget.minWidth!),
      child: body,
    );

    // Nothing to do: dimmed as Material dims a disabled button. Only then:
    // an Opacity is its own compositing layer even at 1, and one per button
    // split every page's picture around each of them. Coming and going
    // inside the FocusButton, it never touches the focus node.
    if (!enabled && !quietWhenDisabled) body = Opacity(opacity: 0.38, child: body);

    final Widget button = widget.frame
        ? body
        : FocusButton(
            focusNode: widget.focusNode,
            autoFocus: widget.autofocus,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTapDown: widget.onSecondaryTapDown,
            onHover: _hover,
            onFocusChanged: _focus,
            borderRadius: radius,
            // This button draws its own marks, in the look's way, and its own wash.
            visualizeFocus: false,
            washOnHover: false,
            child: body,
          );
    // The marks go round the button from outside: FocusButton clips what is
    // inside it to the button's shape, which took the ring away. A ring and a
    // glow are strokes, not spread shadows - a spread shadow is a filled shape,
    // and on a see-through fill it showed as a solid slab.
    Widget marked = CustomPaint(
      foregroundPainter: _marked && look.focusMark != FocusMark.light && !widget.ownFocusLook
          ? LookFocusMarkPainter(
              radius: radius,
              mark: look.focusMark,
              // On a light, solid fill a light mark vanished: it keeps its
              // light ring and puts a wide dark gap between it and the fill,
              // so a focused pink or white button reads from across a room.
              // Glass's ring is dark in the light theme, and so is its main
              // button: there the gap is the light one.
              ring: look.ringColor,
              edge: look.focusMark == FocusMark.glow ? content : look.ringEdge,
              strongGap: look.focusMark == FocusMark.glow ? solidFill && lightFill == lightRing : lightFill,
            )
          : null,
      child: button,
    );
    // Grown a little when focused - not a row or a side bar entry, which run
    // the width of their pane and would push past it, unless it is asked
    // for: a row with room round it (a settings row in its card) grows by
    // its few pixels ([_RenderPaintScale]).
    final isRow = _isRow;
    final scale = widget.focusScale ?? look.focusScale;
    final grows = scale != 1 && (!isRow || widget.focusScale != null);
    // Always the same wrappers, whatever the state: a wrapper that came and
    // went with focus rebuilt the button under it and the remote lost its
    // place. Only what they paint changes.
    marked = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // A lit control lifts off the page; its fill is opaque, so the
        // shadow stays behind it.
        boxShadow: lit || (widget.ownFocusLook && _marked)
            ? LookFocusMarkPainter.litShadow(row: isRow)
            : const [],
      ),
      child: marked,
    );
    if (grows) {
      // Grown in paint only: the box the remote measures for its next move,
      // and the one a tap lands in, stay where the layout put them. Scaled for
      // real, a grown chip overlapped the row above and the remote went there.
      final child = marked;
      marked = TweenAnimationBuilder<double>(
        tween: Tween(end: _marked ? scale : 1),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        builder: (context, scale, _) => _PaintScale(scale: scale, child: child),
      );
    }
    // A button to a screen reader, whatever is in it; the tooltip is its name
    // when it has no words of its own.
    if (widget.frame) return marked;
    marked = Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      toggled: widget.toggled,
      checked: widget.checked,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      child: marked,
    );
    final tooltip = widget.tooltip;
    return tooltip == null ? marked : Tooltip(message: tooltip, child: marked);
  }
}

/// The ring (a hairline in the surface colour, then the ring) or the glow (a
/// light stroke with a soft blur round it), drawn just inside the control's
/// edge. The one focus mark of the app: [LookButton] and every control that
/// draws itself ([LookFocusMark]) paint it.
class LookFocusMarkPainter extends CustomPainter {
  LookFocusMarkPainter({
    required this.radius,
    required this.mark,
    required this.ring,
    required this.edge,
    this.strongGap = false,
  });

  /// A wider band of the edge colour inside the ring, for a fill as light
  /// (or, under a dark ring, as dark) as the ring.
  final bool strongGap;

  final BorderRadius radius;
  final FocusMark mark;
  final Color ring;
  final Color edge;

  /// The lift under a lit control ([FocusMark.light]). A button lifts off the
  /// page; a [row] (a list row, a side bar entry) sits in its list and only
  /// takes a soft shade - a hard shadow under a full-width row read as a
  /// second edge below it.
  static List<BoxShadow> litShadow({bool row = false}) => row ? _rowShadow : _buttonShadow;
  static const _buttonShadow = [BoxShadow(color: Color(0x59000000), blurRadius: 18, offset: Offset(0, 5))];
  static const _rowShadow = [BoxShadow(color: Color(0x26000000), blurRadius: 12, offset: Offset(0, 2))];

  @override
  void paint(Canvas canvas, Size size) {
    final box = radius.toRRect(Offset.zero & size);
    if (mark == FocusMark.ring) {
      // Inside the button's edge, all of it: drawn outside, a list or a
      // sheet that clips its contents cut the ring off on the side that
      // touched it. The ring on the edge, the hairline just inside it.
      canvas.drawRRect(
        box.deflate(1.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = ring,
      );
      canvas.drawRRect(
        box.deflate(strongGap ? 3.75 : 3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strongGap ? 2.5 : 1
          ..color = edge,
      );
    } else if (mark == FocusMark.glow) {
      // Inside the edge too: the faint halo just within it, the light line on
      // it. As thick as the player's bar needs from across a room: at half
      // this it was lost on a bright scene.
      canvas.drawRRect(
        box.deflate(4.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ring.withValues(alpha: 0.14)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawRRect(
        box.deflate(1.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ring,
      );
      if (strongGap) {
        canvas.drawRRect(
          box.deflate(4.25),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = edge,
        );
      }
    }
  }

  @override
  bool shouldRepaint(LookFocusMarkPainter old) =>
      old.radius != radius || old.mark != mark || old.ring != ring || old.edge != edge || old.strongGap != strongGap;
}

/// Paints its child grown by [scale] about its centre, and nothing else: its
/// size, its hit testing and where its descendants say they are on screen are
/// the child's own, unscaled.
class _PaintScale extends SingleChildRenderObjectWidget {
  const _PaintScale({required this.scale, super.child});

  final double scale;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPaintScale(scale);

  @override
  void updateRenderObject(BuildContext context, _RenderPaintScale renderObject) => renderObject.scale = scale;
}

class _RenderPaintScale extends RenderProxyBox {
  _RenderPaintScale(this._scale);

  /// The most a focused button grows on each side, in pixels.
  static const double _maxGrow = 4;

  double _scale;
  set scale(double value) {
    if (value == _scale) return;
    _scale = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_scale == 1 || size.isEmpty) return super.paint(context, offset);
    // Grown by at most a few pixels a side: a wide button (a sheet's full
    // width Create) grown by the look's share ran out past its panel's edge.
    final grow = _scale - 1;
    final scale = 1 + [grow, _maxGrow * 2 / size.width, _maxGrow * 2 / size.height].reduce((a, b) => a < b ? a : b);
    final centre = offset + size.center(Offset.zero);
    final transform = Matrix4.identity()
      ..translateByDouble(centre.dx, centre.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-centre.dx, -centre.dy, 0, 1);
    context.pushTransform(needsCompositing, Offset.zero, transform, (context, _) => super.paint(context, offset));
  }
}
