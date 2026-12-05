import 'package:flutter/material.dart';

import 'package:collection/collection.dart';

import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// How [model] plays, for marking it among the choices; null for none.
PlaybackType? playbackTypeOf(PlaybackModel? model) => switch (model) {
  DirectPlaybackModel _ => PlaybackType.directStream,
  TranscodePlaybackModel _ => PlaybackType.transcode,
  OfflinePlaybackModel _ => PlaybackType.offline,
  TvPlaybackModel _ => PlaybackType.tv,
  _ => null,
};

Future<PlaybackType?> showPlaybackTypeSelection({
  required BuildContext context,
  required Set<PlaybackType> options,
  PlaybackType? current,
}) async {
  PlaybackType? playbackType;

  await showDialog(
    context: context,
    useSafeArea: false,
    // The frame dims beside the rail (see RailClearScrim).
    barrierColor: Colors.transparent,
    // Framed like every other dialog: on a pad the selection lands inside and
    // stays there, and back or the close button is a way out.
    builder: (context) => TvDialogFrame(
      child: PlaybackDialogue(
        options: options,
        current: current,
        onClose: (type) {
          playbackType = type;
          Navigator.of(context).pop();
        },
      ),
    ),
  );
  return playbackType;
}

class PlaybackDialogue extends StatelessWidget {
  final Set<PlaybackType> options;

  /// How it plays now, marked as every picker marks its choice.
  final PlaybackType? current;
  final Function(PlaybackType type) onClose;
  const PlaybackDialogue({required this.options, required this.onClose, this.current, super.key});

  @override
  Widget build(BuildContext context) {
    return LookDialog(
      // A short list of choices: the width of the other pickers, not the
      // whole window.
      constraints: const BoxConstraints(maxWidth: 440),
      // The panels' one header (the title in their type, the television's
      // close at the end of its line), the choices under it, the current one
      // in the selected fill with its tick.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LookPanelHeader(
            title: context.localized.playbackType,
            close: const TvDialogClose(),
            padding: LookPanelHeader.defaultPadding.copyWith(top: 12),
          ),
          ...options.mapIndexed(
            (index, type) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: LookTile(
                autofocus: current == null ? index == 0 : type == current,
                selected: type == current,
                leading: Icon(type.icon),
                title: Text(type.name(context)),
                trailing: type == current ? const LookStateMark(kind: LookMarkKind.check, value: true) : null,
                onTap: () => onClose(type),
              ),
            ),
          ),
          const SizedBox(
            height: 16,
          )
        ],
      ),
    );
  }
}
