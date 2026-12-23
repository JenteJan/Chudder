import 'package:chudder/wrappers/players/display_hdr.dart';

/// mpv's OpenGL output (`vo=gpu`) in HDR on an Android phone or tablet: the
/// layer's surface tagged BT.2020 PQ with 10-bit buffers, and mpv drawing PQ
/// into it. Android shows such a layer in HDR wherever it is on screen, and
/// everything else stays as it is for SDR: mpv draws the subtitles, and the
/// same layer moves between the full-screen player, the mini player and
/// picture-in-picture.
///
/// HLG films are drawn as PQ too: one kind of surface, and a screen that takes
/// HDR10 always takes it. Android's own mapping counts on a picture of up to
/// 1000 nits where the layer says nothing else, so mpv maps brighter films
/// down to that ([_peakNits]) and Android fits the rest to the screen.
///
/// The surface's kind is fixed when mpv makes its output, so a change makes
/// the output again ([reopen]). The player asks for the film's kind before it
/// opens where the server has said what it is (LibMPV.videoHdrHint), when
/// there is no output yet to make again.
class MpvSurfaceHdrOutput implements HdrVideoOutput {
  MpvSurfaceHdrOutput({required this.setProperty, required this.getProperty, required this.reopen});

  /// Sets an mpv property on the player's context.
  final Future<void> Function(String name, String value) setProperty;

  /// Reads one; empty for a property mpv does not have.
  final Future<String> Function(String name) getProperty;

  /// Makes mpv's output on the layer again, with [applyOptions] before it.
  /// Nothing while there is no surface: the next one gets the options.
  final Future<void> Function() reopen;

  static const _peakNits = 1000;
  static const _surface = 'android-surface-colorspace';

  static const _hdrOptions = {
    _surface: 'bt.2020-pq',
    'egl-output-format': 'rgb10_a2',
    'target-prim': 'bt.2020',
    'target-trc': 'pq',
    'target-peak': '$_peakNits',
  };

  bool _hdr = false;

  /// Whether the output is in HDR now, or is with its next surface.
  bool get hdr => _hdr;

  bool? _canTag;

  /// Whether this libmpv can tag the surface (Chudder's own patch). Without
  /// the tag PQ would show as a grey picture, so HDR then stays off.
  Future<bool> _tags() async => _canTag ??= (await getProperty('options/$_surface')).isNotEmpty;

  /// What the output needs, set before mpv makes it on a surface.
  Future<void> applyOptions() async {
    if (!await _tags()) return;
    for (final MapEntry(:key, :value) in _hdrOptions.entries) {
      await setProperty(key, _hdr ? value : 'auto');
    }
  }

  @override
  bool get followsContent => false;

  @override
  Future<bool> setHdr(bool enabled) async {
    if (enabled == _hdr) return true;
    if (!await _tags()) return !enabled;
    _hdr = enabled;
    await reopen();
    return true;
  }

  /// As mastered: a phone shows HDR relative to its own brightness, which is
  /// what a viewer turns up (see [HdrPlatform.brightens]).
  @override
  Future<void> setHdrPaperWhite(double nits) async {}
}
