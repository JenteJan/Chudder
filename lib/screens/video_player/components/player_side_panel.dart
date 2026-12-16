import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// The way the player's lists open - the episodes, the queue: a panel over
/// the video, the way a streaming service does it. The picture keeps playing,
/// the panel slides in from the side (up from the bottom when the phone is
/// upright), and the barrier closes it.
Future<void> showPlayerSidePanel(BuildContext context, {required WidgetBuilder builder}) {
  // With a mouse it hangs off the button instead: no dim, no slide from the
  // edge, nothing to travel to. [PlayerSidePanel] draws itself as the panel.
  final anchor = anchorForSurface(context);
  if (anchor != null) {
    return showAnchoredSurface<void>(
      context: context,
      anchor: anchor,
      width: 460,
      maxHeight: 640,
      builder: builder,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  playerPanelsOpen.value++;
  // The player paints itself in the dark theme through a Theme of its own.
  // showDialog carries that into what it opens; a general dialog does not,
  // so it is carried by hand or the panel comes up in the app's light theme.
  final themes = InheritedTheme.capture(from: context, to: navigator.context);

  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: context.localized.close,
    barrierColor: ModalScrim.overVideo(context),
    transitionDuration: const Duration(milliseconds: 260),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final fromSide = playerPanelFromSide(context);
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(
            begin: fromSide ? const Offset(0.12, 0) : const Offset(0, 0.12),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (context, animation, secondaryAnimation) {
      // Up from the bottom it is a sheet, and a pull past its top closes it.
      SheetOverscrollDismiss.treatAsSheet(ModalRoute.of(context), !playerPanelFromSide(context));
      return themes.wrap(
        TvDialogFrame(
          child: Align(
            alignment: playerPanelFromSide(context) ? AlignmentDirectional.centerEnd : Alignment.bottomCenter,
            child: Builder(builder: builder),
          ),
        ),
      );
    },
  ).whenComplete(() => playerPanelsOpen.value--);
}

/// How many [showPlayerSidePanel] panels are over the player, for
/// [UncoveredByPlayerPanel].
final ValueNotifier<int> playerPanelsOpen = ValueNotifier(0);

/// The panel's width beside the picture, or its height up from the bottom.
double playerPanelExtent(Size size, {required bool fromSide}) =>
    fromSide ? math.min(460, size.width * 0.9) : size.height * 0.75;

/// Draws [child] only where no side panel covers it.
///
/// The panel's pane is see-through over playing video, so the picture shows
/// through it; the player's own controls under it showed through as well, a
/// faint second SyncPlay button under the panel's header buttons. They stay
/// in the tree, and the selection comes back to the one that opened the
/// panel when it closes.
class UncoveredByPlayerPanel extends StatelessWidget {
  const UncoveredByPlayerPanel({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: playerPanelsOpen,
        child: child,
        builder: (context, open, child) => open == 0
            ? child!
            : ClipRect(
                clipper: UncoveredClipper(
                  fromSide: playerPanelFromSide(context),
                  textDirection: Directionality.of(context),
                ),
                child: child,
              ),
      );
}

/// The part of the player a side panel leaves uncovered: see
/// [UncoveredByPlayerPanel].
class UncoveredClipper extends CustomClipper<Rect> {
  const UncoveredClipper({required this.fromSide, required this.textDirection});

  final bool fromSide;
  final TextDirection textDirection;

  @override
  Rect getClip(Size size) {
    final covered = playerPanelExtent(size, fromSide: fromSide);
    if (!fromSide) return Rect.fromLTWH(0, 0, size.width, math.max(0, size.height - covered));
    final width = math.max(0.0, size.width - covered);
    // The panel comes in at the end: the right, or the left right-to-left.
    return textDirection == TextDirection.ltr
        ? Rect.fromLTWH(0, 0, width, size.height)
        : Rect.fromLTWH(size.width - width, 0, width, size.height);
  }

  @override
  bool shouldReclip(UncoveredClipper oldClipper) =>
      oldClipper.fromSide != fromSide || oldClipper.textDirection != textDirection;
}

/// Whether the panel comes in from the side or up from the bottom. A window
/// wider than it is tall has room beside the picture; an upright phone has
/// room under it.
bool playerPanelFromSide(BuildContext context) => MediaQuery.orientationOf(context) == Orientation.landscape;

/// The panel itself: a header, anything under it (the season pills), and the
/// list filling the rest.
class PlayerSidePanel extends StatelessWidget {
  const PlayerSidePanel(
      {required this.header, required this.child, this.belowHeader = const [], this.embedded = false, super.key});

  final Widget header;
  final List<Widget> belowHeader;
  final Widget child;

  /// Part of the page (under the picture on a phone held upright) rather
  /// than a panel over it: no frame, no fixed size.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final fromSide = playerPanelFromSide(context);
    final hairline = BorderSide(color: colors.onSurface.withValues(alpha: 0.08));
    // Hanging off its button (see [showPlayerSidePanel]): the panel of every
    // such surface, as tall as the list up to what the route allows.
    if (!embedded && AnchoredSurfaceScope.of(context)) {
      return AnchoredPanel(
        header: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [header, ...belowHeader, Divider(height: 1, color: hairline.color)],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: child,
      );
    }
    if (embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, ...belowHeader, Divider(height: 1, color: hairline.color), Expanded(child: child)],
      );
    }
    final corner = LookPanel.radiusFor(ButtonLookData.of(context).look).topLeft;
    // The same panel as the app's sheets and dialogs, attached to the edge it
    // comes in from and rounded on the other side.
    return PlayerPanelMaterial(
      elevation: 1,
      shape: (side) => RoundedRectangleBorder(
        side: side,
        borderRadius: fromSide
            ? BorderRadiusDirectional.horizontal(start: corner).resolve(Directionality.of(context))
            : BorderRadius.vertical(top: corner),
      ),
      child: SizedBox(
        width: fromSide ? playerPanelExtent(size, fromSide: true) : size.width,
        height: fromSide ? size.height : playerPanelExtent(size, fromSide: false),
        child: SafeArea(
          left: false,
          top: fromSide,
          // Rows, tiles and their focus marks stand 16 in from both edges:
          // their own 12, and these 4. Attached to the screen's edge, the
          // panel's far side had been the screen's, and a focused row's mark
          // looked cut off there.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                ...belowHeader,
                Divider(height: 1, color: hairline.color),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the player's sheets and menus are made of: a [LookPanel] - the one
/// panel of the app - in the [shape] given, which is handed the look's
/// hairline.
class PlayerPanelMaterial extends StatelessWidget {
  const PlayerPanelMaterial(
      {required this.shape, required this.child, this.opacity = 0.97, this.elevation = 0, super.key});

  final ShapeBorder Function(BorderSide side) shape;
  final Widget child;

  /// No longer used: the panel's fill is the look's, the same as every other
  /// panel's. Kept so the callers need not change.
  final double opacity;
  final double elevation;

  @override
  // No live blur: over playing video it is redone every frame. Glass draws
  // its denser pane instead.
  Widget build(BuildContext context) =>
      LookPanel(shape: shape, elevation: elevation, blur: false, child: child);
}

/// The panel's title, a quieter line under it, and the close button.
class PlayerSidePanelHeader extends StatelessWidget {
  const PlayerSidePanelHeader(
      {required this.title,
      required this.subtitle,
      this.trailing,
      this.leading,
      this.showClose = true,
      super.key});

  final String title;
  final String subtitle;

  /// Beside the close button: the queue's "clear".
  final Widget? trailing;

  /// Before the title: the more-options menu's small still of what plays.
  final Widget? leading;

  /// Off for a list that is part of the page (the episodes under the picture
  /// on a phone held upright), which has nothing to close.
  final bool showClose;

  @override
  Widget build(BuildContext context) {
    // The app's one panel header: the title where the rows put their words,
    // the tools and the close at the end of the same line.
    return LookPanelHeader(
      title: title,
      subtitle: subtitle,
      leading: leading,
      // Bare, as the close beside them is: a glass capsule of their own
      // read as a second kind of button in the same line.
      actions: [if (trailing != null) PlayerControlPlace(overMedia: false, grouped: true, child: trailing!)],
      close: showClose ? LookCloseButton(onTap: () => Navigator.of(context).pop()) : null,
      padding: LookPanelHeader.defaultPadding.copyWith(top: 8, bottom: 4),
    );
  }
}

/// An item's picture in a panel row: a 16:9 still with how far along it is
/// under it, a tick once watched, and a ring round the one that is playing.
/// Square and smaller for a song.
class PlayerPanelStill extends StatelessWidget {
  const PlayerPanelStill({
    required this.image,
    required this.isCurrent,
    this.played = false,
    this.progress = 0,
    this.blur = false,
    this.square = false,
    this.placeholderIcon = Icons.local_movies_outlined,
    super.key,
  });

  final ImageData? image;
  final bool isCurrent;
  final bool played;

  /// Percent watched.
  final double progress;
  final bool blur;
  final bool square;
  final IconData placeholderIcon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // The ring marks the playing one at rest. On the row the remote is on,
    // the row's own focus mark is the one mark: two rings, one inside the
    // other, read as two things selected.
    final ring = isCurrent && !(Focus.maybeOf(context)?.hasFocus ?? false);
    return SizedBox(
      width: square ? 64 : 136,
      child: AspectRatio(
        aspectRatio: square ? 1 : 16 / 9,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: colors.surfaceContainerHighest,
            border: ring ? Border.all(color: colors.primary, width: 2) : null,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: played && !isCurrent ? 0.55 : 1,
                child: FladderImage(
                  image: image,
                  blurOnly: blur,
                  decodeHeight: 160,
                  placeHolder: Icon(placeholderIcon, color: colors.onSurface.withValues(alpha: 0.3)),
                ),
              ),
              if (played && !isCurrent)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                    child: Icon(Icons.check_rounded, size: 12, color: colors.onPrimary),
                  ),
                ),
              if (!played && progress > 0)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    value: progress / 100,
                    color: colors.primary,
                    backgroundColor: Colors.black.withValues(alpha: 0.5),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
