import 'package:flutter/foundation.dart';

import 'package:chudder/wrappers/players/video_surface.dart';

/// mpv drawing into the layer under the app (see VideoSurface) for a
/// whole session: given the surface once it is made, taken off it before it
/// goes, and told when the size it draws at changes.
///
/// That is the only time mpv's output starts again - the surface made when
/// the first film opens, or again when the app comes back from the
/// background - never as the picture moves between the full-screen player,
/// the floating window, the mini player and picture-in-picture: those move
/// the layer, not mpv.
class MpvLayerOutput {
  MpvLayerOutput({
    required this.setProperty,
    required this.vo,
    required this.onRestarted,
    this.options = const {},
    this.beforeOutput,
    this.sizeProperty = 'android-surface-size',
  });

  /// Sets one of mpv's properties.
  final Future<void> Function(String name, String value) setProperty;

  /// The output mpv draws into the layer with.
  final String vo;

  /// Options that output needs, set before it (VideoOutputPlan.layerOptions).
  final Map<String, String> options;

  /// Where the size mpv draws at goes, null where the layer carries its own
  /// (VideoOutputPlan.layerSizeProperty).
  final String? sizeProperty;

  /// After mpv has a new surface: the picture sought back to where the sound is.
  final Future<void> Function() onRestarted;

  /// After [options], before the output starts on a new surface: what the
  /// player has changed since (its HDR, see MpvColourSpaceHdrOutput).
  final Future<void> Function()? beforeOutput;

  /// Whether the video track is wanted (see BasePlayer.setVideoOutputEnabled).
  bool videoWanted = true;

  int _wid = 0;

  /// Whether there is a surface, and mpv draws into it.
  bool get hasSurface => _wid != 0;

  /// How often mpv was put onto a new surface: its output started again.
  @visibleForTesting
  int restarts = 0;

  /// The surface under the app, from the first film on, let go of at [detach].
  Future<void> attach() async {
    if (VideoSurface.attachedTo(this)) return;
    await VideoSurface.attach(
      owner: this,
      onCreated: _created,
      onChanged: _changed,
      onDestroyed: _destroyed,
    );
  }

  Future<void> detach() => VideoSurface.detach(this);

  /// mpv onto the surface [wid]. The order is media_kit's: the size, then
  /// the surface, then the output - and the video track again, which
  /// mediacodec_embed needs to open its decoder at all, and which [_destroyed]
  /// switched off.
  Future<void> _created(int wid, int width, int height) async {
    if (wid == 0) return;
    _wid = wid;
    restarts++;
    await setProperty('vo', 'null');
    final size = sizeProperty;
    if (size != null) await setProperty(size, '${width}x$height');
    for (final option in options.entries) {
      await setProperty(option.key, option.value);
    }
    await beforeOutput?.call();
    await setProperty('wid', '$wid');
    await setProperty('vo', vo);
    await setProperty('vid', videoWanted ? 'auto' : 'no');
    VideoSurface.drawing.value = true;
    // The output came back: the picture resumes from where the sound is.
    await onRestarted();
  }

  /// mpv's output made again on the same surface, for what is fixed when it is
  /// made ([beforeOutput]: the surface's colour space). The picture is black
  /// for a moment; the sound plays on.
  Future<void> reopen() async {
    final wid = _wid;
    if (wid == 0) return;
    restarts++;
    await setProperty('vid', 'no');
    await setProperty('vo', 'null');
    await beforeOutput?.call();
    // The surface went meanwhile: the next one is made with the options.
    if (_wid != wid) return;
    await setProperty('vo', vo);
    await setProperty('vid', videoWanted ? 'auto' : 'no');
    await onRestarted();
  }

  /// The size mpv draws at: the layer's buffers were made for a picture of
  /// another shape. A resize in mpv, not a new output.
  Future<void> _changed(int width, int height) async {
    final size = sizeProperty;
    if (_wid == 0 || size == null) return;
    await setProperty(size, '${width}x$height');
  }

  /// Off the surface before it goes: a decoder left drawing into it errors.
  /// It goes when the app leaves the screen, other than into
  /// picture-in-picture, and comes back with it.
  ///
  /// The video track goes first. Taken off the output first, mpv rebuilt the
  /// video chain with a track still playing and no surface for the hardware
  /// decoder, and started decoding in software for the moment in between: on
  /// a television a 4K HEVC decoder spinning up, and a burst of log lines from
  /// its threads, on every close of the player.
  Future<void> _destroyed() async {
    if (_wid == 0) return;
    _wid = 0;
    VideoSurface.drawing.value = false;
    await setProperty('vid', 'no');
    await setProperty('vo', 'null');
    await setProperty('wid', '0');
  }
}
