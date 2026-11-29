import 'package:flutter/material.dart';

import 'package:chudder/models/items/media_streams_model.dart';

class MediaStreamHelper {
  final MediaStreamsModel mediaStream;
  final Function(MediaStreamsModel changed)? onItemChanged;

  /// Opens the subtitle finder for the item, when this account can use it.
  /// With it, the subtitle picker shows even when there are no subtitles
  /// yet - that is exactly when it is wanted.
  final VoidCallback? onFindSubtitles;

  /// Opens the list of the item's subtitle files, to remove or replace one.
  final VoidCallback? onManageSubtitles;

  /// The streams are still on their way: the header stands the audio and
  /// subtitle pickers it will almost always have in their places, greyed,
  /// and fills them in when they arrive.
  final bool pending;
  MediaStreamHelper({
    required this.mediaStream,
    this.onItemChanged,
    this.onFindSubtitles,
    this.onManageSubtitles,
    this.pending = false,
  });
}
