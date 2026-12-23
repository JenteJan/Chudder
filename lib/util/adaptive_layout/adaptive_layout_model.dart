import 'package:flutter/material.dart';

import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/poster_defaults.dart';

class LayoutPoints {
  final double start;
  final double end;
  final ViewSize type;
  LayoutPoints({
    required this.start,
    required this.end,
    required this.type,
  });

  LayoutPoints copyWith({
    double? start,
    double? end,
    ViewSize? type,
  }) {
    return LayoutPoints(
      start: start ?? this.start,
      end: end ?? this.end,
      type: type ?? this.type,
    );
  }

  @override
  String toString() => 'LayoutPoints(start: $start, end: $end, type: $type)';

  @override
  bool operator ==(covariant LayoutPoints other) {
    if (identical(this, other)) return true;
    return other.start == start && other.end == end && other.type == type;
  }

  @override
  int get hashCode => start.hashCode ^ end.hashCode ^ type.hashCode;
}

@immutable
class AdaptiveLayoutModel {
  final ViewSize viewSize;
  final LayoutMode layoutMode;
  final InputDevice inputDevice;

  /// What the last pad input came from - a keyboard or a controller - or
  /// null while no pad has been used. See OnScreenKeyboardPolicy.
  ///
  /// Read it with [AdaptiveLayout.padSourceOf]. Not part of what makes two
  /// layouts differ: a remote's arrows may be a keyboard's and its OK is not,
  /// so the first OK changes this, and everything that asks for the layout -
  /// all of Home, behind the page that OK was opening - was built again.
  final PadSource? padSource;

  /// Whether this is a television: a lean-back device, or a computer started
  /// as a media centre (--htpc). Not the same as [inputDevice] being a pad: a
  /// desktop driven with the arrow keys is still a desk. See
  /// [AdaptiveLayout.televisionOf].
  final bool television;
  final TargetPlatform platform;
  final bool isDesktop;
  final PosterDefaults posterDefaults;
  final Map<HomeTabs, ScrollController> controller;
  final double sideBarWidth;
  final double topBarHeight;
  final double statusBarHeight;

  const AdaptiveLayoutModel({
    required this.viewSize,
    required this.layoutMode,
    required this.inputDevice,
    this.padSource,
    this.television = false,
    required this.platform,
    required this.isDesktop,
    required this.posterDefaults,
    required this.controller,
    required this.sideBarWidth,
    required this.topBarHeight,
    required this.statusBarHeight,
  });

  AdaptiveLayoutModel copyWith({
    ViewSize? viewSize,
    LayoutMode? layoutMode,
    InputDevice? inputDevice,
    PadSource? padSource,
    bool? television,
    TargetPlatform? platform,
    bool? isDesktop,
    PosterDefaults? posterDefaults,
    Map<HomeTabs, ScrollController>? controller,
    double? sideBarWidth,
    double? topBarHeight,
    double? statusBarHeight,
  }) {
    return AdaptiveLayoutModel(
      viewSize: viewSize ?? this.viewSize,
      layoutMode: layoutMode ?? this.layoutMode,
      inputDevice: inputDevice ?? this.inputDevice,
      padSource: padSource ?? this.padSource,
      television: television ?? this.television,
      platform: platform ?? this.platform,
      isDesktop: isDesktop ?? this.isDesktop,
      posterDefaults: posterDefaults ?? this.posterDefaults,
      controller: controller ?? this.controller,
      sideBarWidth: sideBarWidth ?? this.sideBarWidth,
      topBarHeight: topBarHeight ?? this.topBarHeight,
      statusBarHeight: statusBarHeight ?? this.statusBarHeight,
    );
  }

  @override
  bool operator ==(covariant AdaptiveLayoutModel other) {
    if (identical(this, other)) return true;
    return other.viewSize == viewSize &&
        other.layoutMode == layoutMode &&
        other.sideBarWidth == sideBarWidth &&
        other.topBarHeight == topBarHeight &&
        other.statusBarHeight == statusBarHeight &&
        other.inputDevice == inputDevice &&
        other.television == television;
  }

  @override
  int get hashCode => Object.hash(
        viewSize,
        layoutMode,
        sideBarWidth,
        topBarHeight,
        statusBarHeight,
        inputDevice,
        television,
      );
}
