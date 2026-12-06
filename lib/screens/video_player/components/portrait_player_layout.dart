import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

/// A phone held upright plays the video in a band across the top and lays the
/// controls out below it, instead of letterboxing a 16:9 picture in the middle
/// of a tall black screen with the controls floating over the black.
///
/// Only on a handheld: a desktop window or a television keeps the overlay,
/// whatever its shape. Not while casting (that has its own remote screen) or
/// in picture-in-picture.
bool usePortraitSplit({
  required bool upright,
  required bool casting,
  required bool pip,
  required bool desktop,
  required bool television,
}) =>
    upright && !casting && !pip && !desktop && !television;

/// [usePortraitSplit] for the player on screen now. The picture and the
/// controls both ask, so they always agree on where the video is.
///
/// The screen's orientation is asked for last, and only by a handheld: asked
/// as the window's size, it had the whole player - the picture and every
/// control - built again on every step of a desktop window being resized.
bool portraitSplitFor(BuildContext context, WidgetRef ref) {
  final casting = ref.watch(videoPlayerProvider).isCasting;
  final pip = ref.watch(pipStateProvider).asData?.value ?? false;
  final desktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;
  final television = ref.watch(argumentsStateProvider.select((value) => value.htpcMode || value.leanBackMode)) ||
      AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  if (casting || pip || desktop || television) return false;
  return usePortraitSplit(
    upright: MediaQuery.orientationOf(context) == Orientation.portrait,
    casting: casting,
    pip: pip,
    desktop: desktop,
    television: television,
  );
}

/// Whether the cast remote can be pulled down to the bar: a phone held
/// upright, touched rather than steered by a remote.
bool castPullable(BuildContext context, WidgetRef ref) =>
    ref.watch(videoPlayerProvider).isCasting &&
    MediaQuery.orientationOf(context) == Orientation.portrait &&
    playerOnPhone(context, ref) &&
    AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch;

/// Whether the player is on a phone: a handheld whose short side is a phone's.
/// A tablet, a desk and a television are not, whichever way they are turned.
/// The upright player and the floating window leave the skip buttons out
/// here: on a screen this small they crowded play.
bool playerOnPhone(BuildContext context, WidgetRef ref) {
  if (AdaptiveLayout.of(context).isDesktop || kIsWeb) return false;
  final television =
      ref.watch(argumentsStateProvider.select((value) => value.htpcMode || value.leanBackMode)) ||
      AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  return !television && MediaQuery.sizeOf(context).shortestSide < 600;
}

/// The band's widest shape. A film wider than this (2.39:1 and the like) is
/// letterboxed in a 16:9 band instead of the band shrinking to its shape: a
/// band that thin had no room for its controls, and the bars above and below
/// the picture take them. A pinch fills the band ([playerFit]).
const double portraitBandMinAspect = 16 / 9;

/// How tall the video band is: the picture's own shape across the full width,
/// never shorter than 16:9, and capped so a tall (vertical) video still
/// leaves the controls room.
double portraitVideoHeight(Size area, double topInset, Size? video) {
  final aspect = video == null || video.isEmpty ? 16 / 9 : video.width / video.height;
  final natural = area.width / min(aspect, portraitBandMinAspect);
  return max(0.0, min(natural, area.height * 0.5 - topInset));
}

/// Where the video band sits: below the status bar, across the width.
Rect portraitVideoRect(Size area, EdgeInsets padding, Size? video) => Rect.fromLTWH(
      0,
      padding.top,
      area.width,
      portraitVideoHeight(area, padding.top, video),
    );

/// How far a finger is pulling the upright player down, toward the floating
/// window. The page follows it, picture and controls together, over the app
/// it will minimize onto; let go far enough (or flick) and it minimizes.
final portraitPullProvider = StateProvider<double>((ref) => 0);

/// How far the pull has to go before letting go minimizes.
const portraitPullToMinimize = 120.0;
