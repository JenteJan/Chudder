import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/video_player/components/player_option_labels.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

/// Which of an item's streams a [TrackPickerButton] picks.
enum TrackPickerKind { version, audio, subtitle }

/// The picker for one of an item's streams away from the player - the
/// version, the audio, the subtitles - on a details page or under the next
/// episode: an icon and the choice by its short name ("English", the same
/// value the player's buttons show), opening the full list.
///
/// [onChanged] gets the streams with the new choice made. The subtitle
/// picker also lists [onFindSubtitles] and [onManageSubtitles] first, when
/// given: a film with a dozen tracks makes the menu taller than the window,
/// and at the bottom they were out of sight.
class TrackPickerButton extends ConsumerWidget {
  const TrackPickerButton({
    required this.kind,
    required this.streams,
    required this.onChanged,
    this.onFindSubtitles,
    this.onManageSubtitles,
    this.focusAlignment = 1.0,
    super.key,
  }) : standIn = false;

  /// The [kind] picker before the item's streams have arrived: in its place
  /// and at its size, greyed and without a label, so the streams turning up
  /// fill it in rather than make room for it.
  TrackPickerButton.standIn({required this.kind, super.key})
    : streams = MediaStreamsModel(versionStreams: const []),
      onChanged = null,
      onFindSubtitles = null,
      onManageSubtitles = null,
      focusAlignment = null,
      standIn = true;

  final bool standIn;

  final TrackPickerKind kind;
  final MediaStreamsModel streams;
  final ValueChanged<MediaStreamsModel>? onChanged;
  final VoidCallback? onFindSubtitles;
  final VoidCallback? onManageSubtitles;

  /// Where the page brings the picker on focus; see [EnumBox.focusAlignment].
  final double? focusAlignment;

  /// Whether there is a choice to make for [kind]: one version of a film is a
  /// fact, not a choice; the same for a single audio track, and for subtitles
  /// when there are none to pick or find.
  static bool offers(TrackPickerKind kind, MediaStreamsModel? streams, {bool canFind = false}) => switch (kind) {
    TrackPickerKind.version => (streams?.versionStreams.length ?? 0) > 1,
    // One audio track is still shown, greyed out: it says which language the
    // film is in, and the row keeps its shape from one film to the next.
    TrackPickerKind.audio => (streams?.audioStreams.length ?? 0) > 0,
    TrackPickerKind.subtitle => (streams?.subStreams.isNotEmpty ?? false) || canFind,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cultures = kind == TrackPickerKind.version || standIn ? null : ref.watch(culturesProvider);
    final (IconData icon, String value) = switch (kind) {
      // Unseen, but the width of what usually comes: most films are in
      // English with the subtitles off, and then nothing moves at all when
      // the real names arrive.
      _ when standIn => (_iconOf(kind), kind == TrackPickerKind.subtitle ? context.localized.off : 'English'),
      TrackPickerKind.version => (_iconOf(kind), streams.currentVersionStream?.detailedResolutionLabel ?? ''),
      // The language only, as everywhere in the player: "English", not
      // "ENGLISH - 5.1". The menu keeps the detail.
      TrackPickerKind.audio => (_iconOf(kind), trackLanguage(context, streams.currentAudioStream, cultures!)),
      TrackPickerKind.subtitle => (_iconOf(kind), trackLanguage(context, streams.currentSubStream, cultures!)),
    };
    void choose(MediaStreamsModel changed) => onChanged?.call(changed);
    // Nothing to choose between: the one track, shown, not a button.
    final only = kind == TrackPickerKind.audio && streams.audioStreams.length == 1;
    final box = EnumBox(
      // The picker's own context, not the page's: asked to bring a whole
      // header to the focus line, the page could only scroll to its top.
      focusAlignment: focusAlignment,
      subtle: true,
      currentWidget: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          // The picker's own content colour, so it follows the look's focus
          // (dark on spotlight's lit fill).
          Icon(icon, size: lookActionIconSize),
          Flexible(
            child: Visibility.maintain(
              visible: !standIn,
              child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
      itemBuilder: (context) => switch (kind) {
        // Two of nothing: a box with a choice in it, so it has the arrow
        // the real one will have, and never opened (see below).
        _ when standIn => [ItemActionButton(label: const SizedBox()), ItemActionButton(label: const SizedBox())],
        TrackPickerKind.version => [
          for (final version in streams.versionStreams)
            ItemActionButton(
              selected: streams.currentVersionStream == version,
              label: Text(version.name),
              action: () => choose(streams.copyWith(versionStreamIndex: version.index)),
            ),
        ],
        // A list of one leaves the box without a menu to open (see EnumBox).
        TrackPickerKind.audio when only => [
          ItemActionButton(selected: true, label: Text(streams.audioStreams.single.displayTitle)),
        ],
        TrackPickerKind.audio => [
          // Not in a browser, which plays a film with the sound that is in it.
          for (final audio in [if (!kIsWeb) AudioStreamModel.no(), ...streams.audioStreams])
            ItemActionButton(
              selected: streams.currentAudioStream == audio,
              label: Text(audio.index == -1 ? context.localized.off : audio.displayTitle),
              action: () => choose(streams.copyWith(defaultAudioStreamIndex: audio.index)),
            ),
        ],
        TrackPickerKind.subtitle => [
          if (onFindSubtitles != null)
            ItemActionButton(
              icon: const Icon(IconsaxPlusLinear.search_normal_1),
              label: Text(context.localized.subtitleFindMore),
              action: onFindSubtitles,
            ),
          if (onManageSubtitles != null && streams.subStreams.any((sub) => sub.isExternal))
            ItemActionButton(
              icon: const Icon(IconsaxPlusLinear.document_text),
              label: Text(context.localized.subtitleManage),
              action: onManageSubtitles,
            ),
          if (onFindSubtitles != null || onManageSubtitles != null) ItemActionDivider(),
          for (final sub in [SubStreamModel.no(), ...streams.subStreams])
            ItemActionButton(
              selected: streams.currentSubStream == sub,
              label: Text(sub.index == -1 ? context.localized.off : subtitleTrackLabel(streams.subStreams, sub)),
              action: () => choose(streams.copyWith(defaultSubStreamIndex: sub.index)),
            ),
        ],
      },
    );
    // Not a stop for the remote either: landing on it would do nothing.
    if (standIn) {
      return IgnorePointer(
        child: ExcludeFocus(child: Opacity(opacity: 0.45, child: box)),
      );
    }
    return only ? ExcludeFocus(child: Opacity(opacity: 0.45, child: box)) : box;
  }

  static IconData _iconOf(TrackPickerKind kind) => switch (kind) {
    TrackPickerKind.version => IconsaxPlusLinear.video_square,
    TrackPickerKind.audio => IconsaxPlusLinear.audio_square,
    TrackPickerKind.subtitle => IconsaxPlusLinear.subtitle,
  };
}

/// The pickers [streams] offers a choice in, side by side and breaking onto
/// another line where they run out of width - under the next episode, say.
class TrackPickerRow extends StatelessWidget {
  const TrackPickerRow({required this.streams, required this.onChanged, super.key});

  final MediaStreamsModel streams;
  final ValueChanged<MediaStreamsModel>? onChanged;

  @override
  Widget build(BuildContext context) {
    final kinds = TrackPickerKind.values.where((kind) => TrackPickerButton.offers(kind, streams)).toList();
    if (kinds.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final kind in kinds)
          PositionProvider(
            position: PositionContext.single,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: lookActionHeight, maxHeight: lookActionHeight),
              child: TrackPickerButton(kind: kind, streams: streams, onChanged: onChanged, focusAlignment: null),
            ),
          ),
      ],
    );
  }
}
