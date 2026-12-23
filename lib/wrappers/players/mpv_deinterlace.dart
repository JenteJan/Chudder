/// Deinterlacing, on Windows: DVDs, live TV and old series store two half
/// pictures in each frame, half a frame time apart. Shown as they are, moving
/// edges look like a comb.
library;

import 'package:flutter/foundation.dart';

/// mpv's `vf` for an interlaced film: the graphics card's own deinterlacer,
/// giving one picture for each half (25 frames a second become 50).
///
/// Not mpv's `deinterlace=auto`: that leaves software decoded video - every
/// DVD, as mpv decodes MPEG-2 in software - to a filter this libmpv does not
/// have, and together with this one it doubles the frame rate twice.
/// `interlaced-only` lets the whole frames in a mixed film through untouched.
const mpvDeinterlaceFilter = 'd3d11vpp=deint=yes:interlaced-only=yes';

/// What is known of the film playing, and what the person wants of it.
@immutable
class InterlacedFilm {
  const InterlacedFilm({this.interlaced = false, this.deinterlace = true});

  /// Whether it has interlaced frames: as the server says, or as mpv finds
  /// once they come (a channel the server never looked into). It stays so for
  /// the rest of the film.
  final bool interlaced;

  /// Off for a film wrongly marked as interlaced.
  final bool deinterlace;

  /// The `vf` this film gets; [canFilter]: mpv draws with Direct3D 11, which
  /// the filter runs on (see mpvRendererInUse).
  String filter({required bool canFilter}) => interlaced && deinterlace && canFilter ? mpvDeinterlaceFilter : '';

  InterlacedFilm copyWith({bool? interlaced, bool? deinterlace}) =>
      InterlacedFilm(interlaced: interlaced ?? this.interlaced, deinterlace: deinterlace ?? this.deinterlace);

  @override
  bool operator ==(Object other) =>
      other is InterlacedFilm && other.interlaced == interlaced && other.deinterlace == deinterlace;

  @override
  int get hashCode => Object.hash(interlaced, deinterlace);
}

/// The film playing. Set anew for each one; the player follows it.
final interlacedFilm = ValueNotifier<InterlacedFilm>(const InterlacedFilm());
