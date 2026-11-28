import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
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
    // The width of the page on a phone. It is the one thing the page wants
    // you to press and there is no room beside it for anything but the menu,
    // so it takes the line rather than sitting in the middle of it. With room
    // to spare - and on the artwork, where it is already large - it hugs its
    // own label as before.
    final fill = !large && AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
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
              mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
              // Apart, not welded on: the restart button is a second, smaller
              // thing beside the play button, not a lump on its end.
              spacing: 8,
              children: [
                _Fills(
                  fill: fill,
                  child: PositionProvider(
                    position: PositionContext.first,
                    child: _PlayButton(
                      onPressed: onPressed,
                      onLongPressed: onLongPressed,
                      autoFocus: autoFocus ?? (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad),
                      forceFocusOutline: forceFocusOutline,
                      progress: progress,
                      buttonTitle: buttonTitle,
                      fill: fill,
                    ),
                  ),
                ),
                if (showRestart)
                  PositionProvider(
                    position: PositionContext.last,
                    child: _RestartButton(
                      onPressed: onPressed,
                      onLongPressed: onLongPressed,
                    ),
                  ),
              ],
            ),
    );
  }
}

/// The play button's share of its row: all that is left of it where the
/// button fills the line, and only what it needs where it does not.
class _Fills extends StatelessWidget {
  final bool fill;
  final Widget child;

  const _Fills({required this.fill, required this.child});

  @override
  Widget build(BuildContext context) => fill ? Expanded(child: child) : Flexible(child: child);
}

class _PlayButton extends StatefulWidget {
  final Function(bool restart)? onPressed;
  final Function(bool restart)? onLongPressed;
  final bool autoFocus;
  final bool forceFocusOutline;
  final double progress;
  final Widget Function(Color) buttonTitle;
  final bool fill;

  const _PlayButton({
    required this.onPressed,
    required this.onLongPressed,
    required this.autoFocus,
    required this.forceFocusOutline,
    required this.progress,
    required this.buttonTitle,
    required this.fill,
  });

  @override
  State<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends State<_PlayButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final radius = look.radiusFor(LookRole.primary);
    final progress = widget.progress;
    // Marked as the remote's selection either way: held itself, or standing
    // for the banner that holds it (see [MediaPlayButton.forceFocusOutline]).
    final forced = widget.forceFocusOutline && !_focused;
    final lit = (_focused || widget.forceFocusOutline) && look.focusMark == FocusMark.light;

    // The look's main action. Part-watched, the rest of it is the quiet
    // secondary fill and the share already seen fills in from the left in
    // the main colour; lit up by the remote it is the look's light, with the
    // share seen as a faint tint.
    final started = progress > 0;
    final restFill = lit ? look.focusFill : (started ? look.secondaryFill : look.primaryFill);
    final restContent = lit ? look.focusContent : (started ? look.secondaryContent : look.primaryContent);

    Widget content = ClipRRect(
      borderRadius: radius,
      child: Stack(
        alignment: Alignment.center,
        children: [
          widget.buttonTitle(restContent),
          if (started)
            Positioned.fill(
              child: ClipRect(
                clipper: _ProgressClipper(progress),
                child: lit
                    ? ColoredBox(color: look.focusContent.withValues(alpha: 0.14))
                    : ColoredBox(
                        color: look.primaryFill,
                        child: widget.buttonTitle(look.primaryContent),
                      ),
              ),
            ),
        ],
      ),
    );
    // Given the line on a phone: the progress has to run the button's whole
    // width, not just its label's.
    if (widget.fill) content = SizedBox(width: double.infinity, child: content);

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
      child: content,
    );
    // Always wrapped, whatever [forced] is: in classic the wrappers came and
    // went with it, which rebuilt the button under them - its focus node
    // and all - as the banner took and gave up the remote's selection.
    return AnimatedScale(
      scale: forced ? look.focusScale : 1,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: LookFocusMark(visible: forced, radius: radius, child: button),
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
