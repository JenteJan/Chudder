import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

/// Whether what is open should carry television controls right now.
///
/// The launch flags say how the session was started; the input device says
/// what is in the user's hand this minute. A desktop driven with the arrow
/// keys is a pad, and every dialog and sheet needs its way out then too - the
/// flags alone left them all without one.
bool tvControlsOf(BuildContext context, WidgetRef ref) =>
    // read, not watch: the flags never change after launch, and this is asked
    // from lifecycle callbacks as well as build. The input device is an
    // inherited lookup, which rebuilds the asker when it changes.
    ref.read(televisionProvider) || AdaptiveLayout.maybeOf(context)?.data.inputDevice == InputDevice.dPad;

/// A close button that belongs to the dialog it sits in.
///
/// Nothing at all anywhere but a television, so it can be dropped into any
/// header unconditionally.
///
/// It is one button and not a button inside a [Focus]: an Activate - what the
/// select key sends - is delivered to the node that holds focus, so a wrapper
/// node around a button takes the selection and then has nothing to do with it.
/// The focus is watched from an ancestor that cannot hold it instead.
class TvDialogClose extends ConsumerWidget {
  const TvDialogClose({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!tvControlsOf(context, ref)) return const SizedBox.shrink();

    // The app's one close: nothing at rest, the look's own focus mark, the
    // same button a sheet's header and a dialog's title line carry.
    return const LookCloseButton();
  }
}

/// Puts a close button on the top-right of a dialog's own surface.
///
/// Wraps the dialog's *content*, not the dialog: a Stack takes the size of its
/// child, so from in there the corner it pins to is the card's corner rather
/// than the screen's, and the button reads as part of the dialog instead of
/// something floating over it.
class TvDialogSurface extends ConsumerWidget {
  final Widget child;

  /// Room to leave for the button, when the content would otherwise run under
  /// it. Dialogs with a title line rarely need any.
  final EdgeInsets contentPadding;

  const TvDialogSurface({required this.child, this.contentPadding = EdgeInsets.zero, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!tvControlsOf(context, ref)) return child;

    return Stack(
      children: [
        Padding(padding: contentPadding, child: child),
        // Level with a title's line and in from the rounded corner, where a
        // sheet's header puts its close.
        const Positioned(top: 16, right: LookPanelHeader.endInset, child: TvDialogClose()),
      ],
    );
  }
}

/// Keeps the pad inside what is open, and lets back close it.
///
/// Without this the pad walks out of the dialog and into the player behind it,
/// which is invisible under the barrier: the selection simply vanishes and
/// nothing responds.
class TvDialogFrame extends ConsumerStatefulWidget {
  final Widget child;

  /// Kept for call sites that pass it; the frame no longer lays anything out.
  final bool fill;

  const TvDialogFrame({required this.child, this.fill = true, super.key});

  @override
  ConsumerState<TvDialogFrame> createState() => _TvDialogFrameState();
}

class _TvDialogFrameState extends ConsumerState<TvDialogFrame> {
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'tvDialog');

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
    // A scope given autofocus takes the focus itself and stops there, leaving
    // the selection on nothing: there is no control to see it on and no control
    // to move away from, so the pad appears dead. Put it on something real.
    //
    // Only once whatever inside asks for autofocus has had its turn, which
    // Flutter gives it in a microtask after the frame: done straight from the
    // frame, this got there first, put the selection on the first control in
    // reading order - usually the close button in the corner - and the
    // dialog's own choice (the item playing, the button to confirm) was
    // dropped as already answered.
    //
    // Nor on the close: reading order puts the one in the header's corner
    // first, and a menu or a list of links opened on it cost a press every
    // time. The first entry after it, unless the close is all there is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduleMicrotask(() {
        if (!mounted || !tvControlsOf(context, ref)) return;
        if (_scope.focusedChild != null) return;
        _placeOnceThere(DateTime.now());
      });
    });
  }

  /// [_placeOnFirstEntry] now, and again after the next frames while the
  /// selection stays on nothing, for a moment: entries that arrive late build
  /// in a frame of their own, and nothing moves the selection when they do.
  void _placeOnceThere(DateTime since) {
    if (!mounted || !_onNothing() && _scope.hasFocus) return;
    _placeOnFirstEntry();
    if (DateTime.now().difference(since) > const Duration(seconds: 2)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduleMicrotask(() {
        if (mounted && _onNothing()) _placeOnceThere(since);
      });
    });
  }

  /// Set while a move made here has yet to land: a second "next" asked in that
  /// time, from the frame and the focus listener both, went one entry further.
  bool _placing = false;

  void _placeOnFirstEntry() {
    if (_placing) return;
    _placing = true;
    _scope.nextFocus();
    // The move lands in the focus manager's own microtask, queued by now.
    scheduleMicrotask(() {
      _placing = false;
      if (!mounted || !LookCloseButton.isClose(FocusManager.instance.primaryFocus)) return;
      final close = FocusManager.instance.primaryFocus;
      _scope.nextFocus();
      scheduleMicrotask(() {
        // Round to a second close (one in a header, one at the foot):
        // back to the first, which is where a lone close leaves it too.
        final now = FocusManager.instance.primaryFocus;
        if (mounted && now != close && LookCloseButton.isClose(now)) close?.requestFocus();
      });
    });
  }

  /// Whether the selection is on the frame itself: on no control at all.
  bool _onNothing() => FocusManager.instance.primaryFocus == _scope;

  /// Takes the selection back when something underneath took it while this
  /// is the top of the screen.
  ///
  /// Flutter gives a control with autofocus the focus whenever its page has
  /// none yet, even with a dialog over that page. On a slow television the
  /// first-run settings dialog opened before the home page had built its
  /// rows; the first card then took the focus out from under the dialog and
  /// the remote steered the page behind it.
  void _keepFocus() {
    if (!mounted || !tvControlsOf(context, ref)) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    // Left on nothing: the entries were not there yet when the frame looked
    // (a sheet whose rows come a frame late on a slow television), or the one
    // that had it was rebuilt away. Nothing showed the selection until the
    // first press, which then went to the close in the corner. Back onto the
    // first entry, once there is one; rate-limited with the reclaims below.
    if (_onNothing()) {
      if (_reclaimAllowed()) _placeOnceThere(DateTime.now());
      return;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused == _scope || _scope.hasFocus) return;
    // Something on the screen outside any route - an overlay this dialog put
    // up - is left alone; only a page underneath gives it back.
    final focusedRoute = focused.context == null ? null : ModalRoute.of(focused.context!);
    if (focusedRoute == null || focusedRoute == ModalRoute.of(context)) return;
    if (!_reclaimAllowed()) return;
    final back = _scope.focusedChild;
    if (back != null) {
      back.requestFocus();
    } else {
      _scope.nextFocus();
    }
  }

  // Never a tug of war: something under that asks again every frame would
  // have the two pass the selection back and forth for as long as this is
  // open. A few times a second at most, then the page keeps it.
  bool _reclaimAllowed() {
    final now = DateTime.now();
    if (now.difference(_reclaimWindow) > const Duration(seconds: 1)) {
      _reclaimWindow = now;
      _reclaims = 0;
    }
    return ++_reclaims <= 5;
  }

  DateTime _reclaimWindow = DateTime.fromMillisecondsSinceEpoch(0);
  int _reclaims = 0;

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Nothing at a desk. Escape already dismisses these there, and taking the
    // key first would only risk closing two things at once.
    if (!tvControlsOf(context, ref)) return widget.child;

    return FocusScope(
      node: _scope,
      // Pulls the selection off whatever held it underneath and into here.
      autofocus: true,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey != LogicalKeyboardKey.escape && event.logicalKey != LogicalKeyboardKey.goBack) {
            return KeyEventResult.ignored;
          }
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        },
        child: widget.child,
      ),
    );
  }
}

/// [showDialog] with the pad kept inside the dialog and back closing it.
///
/// [barrierColor] left out, [defaultDialogScrim]; a dialog opened over
/// another passes [ModalScrim.nested].
Future<T?> showTvDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  bool useSafeArea = true,
  Color? barrierColor,
}) =>
    showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      useRootNavigator: useRootNavigator,
      useSafeArea: useSafeArea,
      // The whole window, the chrome above the pages too (see [ModalDim]).
      barrierColor: barrierColor ?? defaultDialogScrim(context),
      builder: (context) => TvDialogFrame(child: Builder(builder: builder)),
    );

/// The dim for a dialog that asks for none: [ModalScrim.overVideo] straight
/// over the playing film, as the player's own panels have, so every dialog
/// over the picture stands out of it alike; null (the theme's
/// [ModalScrim.base]) anywhere else.
///
/// Straight over the film means asked from the player's page, or from the
/// navigator itself (the "still watching?" question), while the player is
/// open. A dialog asked from inside a panel or another dialog is over that,
/// which already dims the film.
Color? defaultDialogScrim(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route != null && route is! PageRoute) return null;
  final playerOpen = ProviderScope.containerOf(context, listen: false).read(isVideoPlayerRouteOpenProvider);
  return playerOpen ? ModalScrim.overVideo(context) : null;
}

/// The focus half on its own, for a sheet that hosts its own close button.
class TvModalScope extends StatelessWidget {
  final Widget child;

  const TvModalScope({required this.child, super.key});

  @override
  Widget build(BuildContext context) => TvDialogFrame(child: child);
}
