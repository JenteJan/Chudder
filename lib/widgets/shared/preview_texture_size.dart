import 'dart:async';
import 'dart:developer';

import 'package:flutter/widgets.dart';

import 'package:chudder/wrappers/players/video_texture_size.dart';

/// The texture a card preview draws into on Windows: as large as the card
/// needs, by the rule the player sizes its own to the window with (see
/// [videoTextureTarget]), and next to nothing while no preview plays.
///
/// At the film's own size a 4K film took some four textures of 33 MB for a
/// card a few hundred pixels wide - and the player, which is kept, held on to
/// them for as long as the app ran.
class PreviewTextureSize {
  /// [_resize] sizes the texture (see [setVideoTextureSize]).
  PreviewTextureSize(this._resize);

  final Future<void> Function(Size?) _resize;

  /// The texture with nothing to show; the player is made with it too, so the
  /// first film never gets one of its own size.
  static const released = Size(1, 1);

  /// How long after a preview stops its textures go: moving from card to card
  /// need not make them again each time.
  static const releaseAfter = Duration(seconds: 1);

  Size _card = Size.zero;
  Size? _size = released;
  bool _open = false;
  Timer? _release;

  /// A preview opens on a card of [card] physical pixels. The texture is
  /// sized once its film's shape is known ([setSource]).
  void open(Size card) {
    _release?.cancel();
    _card = card;
    _open = true;
  }

  /// The film's size, rotation applied. One that comes in after the preview
  /// stopped is not heeded.
  void setSource(Size film) {
    if (_open && !film.isEmpty) _send(videoTextureTarget(film, _card));
  }

  /// The player has stopped.
  void stopped() {
    _open = false;
    _release?.cancel();
    _release = Timer(releaseAfter, () => _send(released));
  }

  void _send(Size? size) {
    if (size == _size) return;
    final before = _size;
    _size = size;
    unawaited(
      _resize(size).catchError((Object error) {
        if (_size == size) _size = before;
        log('Unable to resize the preview texture: $error');
      }),
    );
  }

  void dispose() => _release?.cancel();
}
