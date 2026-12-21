import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';

/// The play/pause button of what plays, on every surface - the full player,
/// the television's, the bars, the floating window, the end screen. Playing
/// and [playbackLoadingProvider] are read here, so a change to either
/// rebuilds the button alone, and every surface shows the one loading.
/// A press goes through userPlayOrPause, a SyncPlay group's way included.
class PlaybackPlayButton extends ConsumerWidget {
  const PlaybackPlayButton({this.size = 48, this.focusNode, this.autofocus = false, super.key});

  final double size;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
    final loading = ref.watch(playbackLoadingProvider);
    return PlayerPlayButton(
      size: size,
      playing: playing,
      loading: loading,
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: () => ref.read(videoPlayerProvider.notifier).userPlayOrPause(),
    );
  }
}
