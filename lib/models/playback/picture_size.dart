import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/util/settings_fields.dart';

/// "Picture size": how the film sits on the screen.
enum PictureSize {
  /// Fills the screen where that cuts off little ([automaticCutLimit]), the
  /// whole picture elsewhere.
  automatic,

  /// All of it, with bars where its shape is not the screen's.
  whole,

  /// No bars: what does not fit is cut off.
  fill,

  /// No bars and nothing cut off, the picture pulled out of shape.
  stretch;

  /// Until one is picked: a phone's screen is wider than any film, where a
  /// little off the edge is a good trade; a computer and a television show
  /// the film as it was made.
  static PictureSize get platformDefault => SettingFields.cameraArea.appliesHere ? automatic : whole;
}

/// The most [PictureSize.automatic] cuts off to fill the screen.
const double automaticCutLimit = 0.08;

/// The narrowest shape a phone held upright gives its video band.
const double pictureBandAspect = 16 / 9;

/// The size the server gives [streams]' picture, null when it says nothing.
Size? serverPictureSize(MediaStreamsModel? streams) {
  final video = streams?.videoStreams.firstOrNull;
  if (video == null || video.width <= 0 || video.height <= 0) return null;
  return Size(video.width.toDouble(), video.height.toDouble());
}

/// The share of [video] lost when it fills [area]; null when either is
/// unknown.
double? pictureCutOff(Size? video, Size? area) {
  if (video == null || area == null || video.isEmpty || area.isEmpty) return null;
  final film = video.width / video.height;
  final screen = area.width / area.height;
  return 1 - math.min(film, screen) / math.max(film, screen);
}

/// What was chosen, and where the picture is shown: everything that decides
/// how it is laid out but the two sizes. The one place that is decided, for
/// the player, its glow, its flight out of the floating window, the menu and
/// the native player.
class PictureChoice {
  const PictureChoice(this.size, {this.filled, this.upright = false, this.inBand = false});

  /// The setting.
  final PictureSize size;

  /// Pinched for the film playing: filled or whole, over [size].
  final bool? filled;

  /// The screen is taller than it is wide.
  final bool upright;

  /// Upright, in the band across the top of a phone.
  final bool inBand;

  /// What is asked for: the pinch, or else the setting.
  PictureSize get asked => switch (filled) {
    true => PictureSize.fill,
    false => PictureSize.whole,
    null => size,
  };

  /// Whether [asked] has a say. Upright the picture is whole - filling would
  /// leave a thin slice of it - but for a film wider than the band it is in.
  bool appliesTo(Size? video) =>
      !upright || (inBand && video != null && !video.isEmpty && video.width / video.height > pictureBandAspect + 0.01);

  /// What the picture really does: [asked], or whole where it has no say.
  /// Automatic stays itself, being whole there of its own accord.
  PictureSize shownAs(Size? video) => appliesTo(video) || asked == PictureSize.automatic ? asked : PictureSize.whole;

  /// How [video] is laid in [area], the part of the screen it may use.
  BoxFit fitFor(Size? video, Size? area) => switch (shownAs(video)) {
    PictureSize.whole => BoxFit.contain,
    PictureSize.fill => BoxFit.cover,
    PictureSize.stretch => BoxFit.fill,
    PictureSize.automatic =>
      appliesTo(video) && (pictureCutOff(video, area) ?? 1) <= automaticCutLimit ? BoxFit.cover : BoxFit.contain,
  };

  @override
  bool operator ==(Object other) =>
      other is PictureChoice &&
      other.size == size &&
      other.filled == filled &&
      other.upright == upright &&
      other.inBand == inBand;

  @override
  int get hashCode => Object.hash(size, filled, upright, inBand);
}

/// The stored picture size. Up to 0.17 there were seven fits (`videoFit`) and
/// a switch over them (`fillScreen`), which also gave the picture the room
/// around the camera. `contain` was the default and written with everything
/// else, so it is no choice; the rest takes the size that looks most like it:
/// fit width filled a phone's wide screen and showed the whole film on a
/// 16:9 one, fit height the other way round.
Object? readPictureSize(Map<dynamic, dynamic> json, String key) {
  if (json.containsKey(key)) return json[key];
  final handheld = SettingFields.cameraArea.appliesHere;
  if (handheld && json['fillScreen'] == true) return PictureSize.fill.name;
  return switch (json['videoFit']) {
    'cover' => PictureSize.fill.name,
    'fill' => PictureSize.stretch.name,
    'fitWidth' => (handheld ? PictureSize.fill : PictureSize.whole).name,
    'fitHeight' => (handheld ? PictureSize.automatic : PictureSize.fill).name,
    'none' || 'scaleDown' => PictureSize.whole.name,
    _ => null,
  };
}

/// The stored use of the room around the camera: on for who had the old
/// switch on, which gave it with the rest.
Object? readCameraArea(Map<dynamic, dynamic> json, String key) =>
    json.containsKey(key) ? json[key] : SettingFields.cameraArea.appliesHere && json['fillScreen'] == true;
