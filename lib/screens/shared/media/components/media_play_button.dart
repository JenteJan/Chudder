import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/key_steering.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class MediaPlayButton extends ConsumerWidget {
  final ItemBaseModel? item;
  final bool forceFocusOutline;
  final bool showRestartOption;
  final Function(bool restart)? onPressed;
  final Function(bool restart)? onLongPressed;

  /// Television scale: the same button with room around its label.
  ///
  /// Sized for the far end of a room rather than for a mouse. Only the copy
  /// that sits out on the artwork asks for this - the one down in the action
  /// row has to stay the height of the stream pickers beside it.
  final bool large;

  /// Whether this is the button the page opens on.
  ///
  /// Defaults to every play button on a remote, which is right while there is
  /// one of them on the page. A page that puts a second copy on its artwork
  /// has to say which of the two, or both claim the first frame and the one
  /// that wins is whichever was built last.
  final bool? autoFocus;

  const MediaPlayButton({
    required this.item,
    this.forceFocusOutline = false,
    this.showRestartOption = true,
    this.onPressed,
    this.onLongPressed,
    this.large = false,
    this.autoFocus,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = (item?.progress ?? 0) / 100.0;
    final showRestart = progress != 0 && showRestartOption;
    // Its own size everywhere, the row it is in centred on a phone: across
    // the whole line it looked like a bar rather than a button. On a phone it
    // keeps a fair minimum, so "Play" is still an easy thing to hit.
    final phone = !large && AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final theme = Theme.of(context);

    Widget buttonTitle(Color contentColor) {
      // The action row's one height, whatever the label's font makes of it;
      // the television copy out on the artwork hugs its bigger label.
      return Container(
        height: large ? null : lookActionHeight,
        padding: EdgeInsets.symmetric(horizontal: large ? 28 : 16, vertical: large ? 16 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          // Centred rather than started, because the button is given its width
          // on a phone instead of taking it: the progress copy of this row is
          // laid out at the button's full width, and started, the label under
          // the progress sat left of the label above it.
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                item?.actionButtonLabel(context.localized) ?? "",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (large ? theme.textTheme.headlineSmall : theme.textTheme.titleMedium)?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: contentColor,
                ),
              ),
            ),
            SizedBox(width: large ? 12 : 4),
            ChudderPlayIcon(
              size: large ? 32 : null,
              color: contentColor,
            ),
          ],
        ),
      );
    }

    return AnimatedFadeSize(
      duration: const Duration(milliseconds: 250),
      child: onPressed == null
          ? const SizedBox.shrink(key: ValueKey('empty'))
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              // Apart, not welded on: the restart button is a second, smaller
              // thing beside the play button, not a lump on its end.
              spacing: 8,
              children: [
                Flexible(
                  child: PositionProvider(
                    position: PositionContext.first,
                    child: _PlayButton(
                      onPressed: onPressed,
                      onLongPressed: onLongPressed,
                      autoFocus: autoFocus ?? (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad),
                      forceFocusOutline: forceFocusOutline,
                      progress: progress,
                      minWidth: phone ? 160 : 0,
                      buttonTitle: buttonTitle,
                    ),
                  ),
                ),
                if (showRestart)
                  PositionProvider(
                    position: PositionContext.last,
                    child: _RestartButton(onPressed: onPressed, onLongPressed: onLongPressed),
                  ),
              ],
            ),
    );
  }
}

class _PlayButton extends StatefulWidget {
  final Function(bool restart)? onPressed;
  final Function(bool restart)? onLongPressed;
  final bool autoFocus;
  final bool forceFocusOutline;
  final double progress;
  final Widget Function(Color) buttonTitle;

  /// The least the button is wide. Inside it, round what the progress fills:
  /// given to the button from outside, the label and its fill kept their own
  /// width in the middle of it, and the share seen started a strip in from
  /// the left edge.
  final double minWidth;

  const _PlayButton({
    required this.minWidth,
    required this.onPressed,
    required this.onLongPressed,
    required this.autoFocus,
    required this.forceFocusOutline,
    required this.progress,
    required this.buttonTitle,
  });

  @override
  State<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends State<_PlayButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    // Turned over for a remote or a keyboard only, as every button's mark is:
    // with a mouse or a finger it stood white after a return to the page.
    valueListenable: KeySteering.listenable,
    builder: (context, steering, _) => _build(context, _focused && steering),
  );

  Widget _build(BuildContext context, bool focused) {
    final look = ButtonLookData.of(context);
    final radius = look.radiusFor(LookRole.primary);
    final progress = widget.progress;
    // Marked as the remote's selection either way: held itself, or standing
    // for the banner that holds it (see [MediaPlayButton.forceFocusOutline]).
    final forced = widget.forceFocusOutline && !focused;
    final selected = focused || widget.forceFocusOutline;
    final started = progress > 0;
    final colors = Theme.of(context).colorScheme;

    // Selected, each look's play button becomes another button, chosen per
    // look side by side over the artwork:
    // - Classic turns over: the page's ink with the page's colour on it, the
    //   strongest mark there is, where a ring round the blue was easy to miss.
    // - Glass rests as frosted glass with a light rim and fills to solid
    //   white: white both ways, as it was, left only a hairline between them.
    // - Spotlight lights up as every Spotlight control does.
    final glass = look.look == ButtonLook.glass;
    final classic = look.look == ButtonLook.classic;
    final ownLook = glass || classic;
    final pane = colors.brightness == Brightness.dark ? Colors.white : Colors.black;

    final Color fill;
    final Color content;
    // The share seen, over [fill] from the left: drawn in [seenFill] with the
    // label in [seenContent], or as a faint tint when null.
    final Color? seenFill;
    final Color seenContent;
    Color? rim;
    if (classic && selected) {
      fill = colors.onSurface;
      content = colors.surface;
      seenFill = null;
      seenContent = content;
    } else if (glass && selected) {
      fill = look.primaryFill;
      content = look.primaryContent;
      seenFill = null;
      seenContent = content;
    } else if (glass) {
      (:fill, :content, border: rim) = look.mainButton;
      seenFill = pane.withValues(alpha: 0.22);
      seenContent = content;
    } else if (selected && look.focusMark == FocusMark.light) {
      fill = look.focusFill;
      content = look.focusContent;
      seenFill = null;
      seenContent = content;
    } else {
      // At rest: the look's main action. Part-watched, the rest of it is the
      // quiet secondary fill and the share seen fills in the main colour.
      fill = started ? look.secondaryFill : look.primaryFill;
      content = started ? look.secondaryContent : look.primaryContent;
      seenFill = look.primaryFill;
      seenContent = look.primaryContent;
    }
    final restFill = fill;
    final restContent = content;

    Widget label = ClipRRect(
      borderRadius: radius,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: widget.minWidth),
        child: Stack(
          alignment: Alignment.center,
          children: [
            widget.buttonTitle(restContent),
            if (started)
              Positioned.fill(
                child: ClipRect(
                  clipper: _ProgressClipper(progress),
                  child: seenFill == null
                      ? ColoredBox(color: content.withValues(alpha: 0.14))
                      : ColoredBox(
                          color: seenFill,
                          child: widget.buttonTitle(seenContent),
                        ),
                ),
              ),
          ],
        ),
      ),
    );

    Widget button = LookButton(
      role: LookRole.primary,
      onTap: () => widget.onPressed?.call(false),
      onLongPress: () => widget.onLongPressed?.call(false),
      autofocus: widget.autoFocus,
      onFocusChanged: (value) {
        if (value != _focused) setState(() => _focused = value);
      },
      // Sized by its label, which holds the action row's height (see
      // buttonTitle): the progress fill has to run the button's full height.
      height: null,
      padding: EdgeInsets.zero,
      fill: restFill,
      content: restContent,
      border: rim,
      // Frosted over the artwork: a dark tint under it keeps the label read
      // on a bright poster.
      overMedia: glass,
      ownFocusLook: ownLook,
      focusScale: glass ? 1.05 : (classic ? 1 : null),
      child: label,
    );
    // Always wrapped, whatever [forced] is: in classic the wrappers came and
    // went with it, which rebuilt the button under them - its focus node
    // and all - as the banner took and gave up the remote's selection.
    return AnimatedScale(
      scale: forced ? (glass ? 1.05 : (classic ? 1 : look.focusScale)) : 1,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      // The looks that turn into another button show the banner's selection
      // that way already.
      child: LookFocusMark(visible: forced && !ownLook, radius: radius, child: button),
    );
  }
}

class _RestartButton extends StatelessWidget {
  final Function(bool restart)? onPressed;
  final Function(bool restart)? onLongPressed;
  const _RestartButton({
    required this.onPressed,
    required this.onLongPressed,
  });

  @override
  Widget build(BuildContext context) {
    // The same quiet fill the stream pickers and the menu button wear.
    return LookButton(
      role: LookRole.secondary,
      onTap: () => onPressed?.call(true),
      onLongPress: () => onLongPressed?.call(true),
      tooltip: context.localized.playFromStart(''),
      height: lookActionHeight,
      width: lookActionHeight,
      padding: EdgeInsets.zero,
      onFocusChanged: (value) {
        if (value) {
          context.ensureVisible(
            alignment: 1.0,
          );
        }
      },
      child: const Icon(IconsaxPlusLinear.refresh, size: lookActionIconSize),
    );
  }
}

class _ProgressClipper extends CustomClipper<Rect> {
  final double progress;
  _ProgressClipper(this.progress);

  @override
  Rect getClip(Size size) {
    final w = (progress.clamp(0.0, 1.0) * size.width);
    return Rect.fromLTWH(0, 0, w, size.height);
  }

  @override
  bool shouldReclip(covariant _ProgressClipper old) => old.progress != progress;
}
