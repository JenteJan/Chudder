import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';

/// Segment skipping - intro, recap, commercial, preview - for the minimized
/// players.
///
/// The fullscreen controls carry both the skip button and the auto-skip, and
/// minimizing pops the player route out from under them: an intro reached from
/// the floating window or the bar could until now neither be skipped nor skip
/// itself. This puts both back and leaves the drawing to [builder], so each
/// surface can offer it in its own language.
///
/// Outros are deliberately left out: by then the next-up button is already on
/// screen offering the next episode, which is the better answer than seeking
/// to the last second of this one.
class MinimizedSegmentSkip extends ConsumerStatefulWidget {
  const MinimizedSegmentSkip({required this.builder, super.key});

  /// Draws the affordance for [segment]; only called while one is on offer.
  /// [dimmed] is set once the segment is well underway - the same fade the
  /// fullscreen button uses to get out of the way without vanishing.
  final Widget Function(BuildContext context, MediaSegment segment, VoidCallback skip, bool dimmed) builder;

  @override
  ConsumerState<MinimizedSegmentSkip> createState() => _MinimizedSegmentSkipState();
}

class _MinimizedSegmentSkipState extends ConsumerState<MinimizedSegmentSkip> {
  /// Segment an auto-skip is already on its way for, so the position ticks
  /// that arrive before the seek lands don't fire it again.
  String? _autoSkipping;

  void _skip(MediaSegment segment, {String? remember}) {
    ref.read(videoPlayerProvider.notifier).userSeek(segment.end);
    if (remember == null) return;
    // Deferred: this runs from build for an auto-skip, where providers can't
    // be written to.
    Future(() {
      if (!mounted) return;
      final skipped = ref.read(mediaPlaybackProvider).skippedSegments;
      ref
          .read(mediaPlaybackProvider.notifier)
          .update((state) => state.copyWith(skippedSegments: {...skipped, remember}));
    });
  }

  @override
  Widget build(BuildContext context) {
    final segments = ref.watch(playBackModel.select((value) => value?.mediaSegments));
    if (segments == null) return const SizedBox.shrink();

    // The position only inside a segment: outside one - most of a film -
    // nothing here changes with it, and this rebuilt with every tick. Inside
    // one, to the second, as the other minimized controls take it: what it
    // decides (shown, half shown, gone a second before the end) moves in
    // seconds, and it rebuilt with every tick of each intro.
    final position = ref.watch(
      mediaPlaybackProvider.select(
        (value) =>
            segments.atPosition(value.position) == null ? null : Duration(seconds: value.position.inSeconds),
      ),
    );
    final segment = position == null ? null : segments.atPosition(position);
    if (position == null || segment == null || segment.type == MediaSegmentType.outro) {
      if (_autoSkipping != null) _autoSkipping = null;
      return const SizedBox.shrink();
    }

    final skipType = ref.watch(videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings[segment.type]));
    if (skipType == null || skipType == SegmentSkip.none) return const SizedBox.shrink();

    final visibility = segment.visibility(position);
    if (visibility == SegmentVisibility.hidden) return const SizedBox.shrink();

    // Nearly at its end: a seek can land a little short of where it was sent,
    // and offering the segment again would seek to where we already are.
    if (segment.end - position < const Duration(seconds: 1)) return const SizedBox.shrink();

    final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering));
    final skipped = ref.watch(mediaPlaybackProvider.select((value) => value.skippedSegments));
    final autoSkip =
        !buffering &&
        (skipType == SegmentSkip.skip || (skipType == SegmentSkip.skipOnce && !skipped.contains(segment.skipId))) &&
        ref.read(videoPlayerProvider.notifier).canAutoSkipSegment(segment);

    if (autoSkip) {
      if (_autoSkipping != segment.skipId) {
        _autoSkipping = segment.skipId;
        _skip(segment, remember: segment.skipId);
      }
      // No button for a segment that is skipping itself.
      return const SizedBox.shrink();
    }
    _autoSkipping = null;

    // A manual skip stays unremembered, like the fullscreen button: "skip
    // once" means once by itself, not once ever.
    return widget.builder(context, segment, () => _skip(segment), visibility == SegmentVisibility.partially);
  }
}

/// The skip button of a minimized surface, in the full player's style (its
/// `SkipSegmentButton`): a raised button with "Skip Intro" and the skip glyph.
/// [compact] keeps only the glyph, with the label in its tooltip, for a row
/// with no room for words; [scale] sizes it to the surface.
class MinimizedSkipButton extends StatelessWidget {
  const MinimizedSkipButton({
    required this.segment,
    required this.onSkip,
    this.dimmed = false,
    this.compact = false,
    this.scale = 1,
    this.maxWidth,
    this.overMedia = false,
    super.key,
  });

  final MediaSegment segment;
  final VoidCallback onSkip;

  /// Faded once the segment is well underway: in the way more than it is
  /// useful by then, but still working.
  final bool dimmed;
  final bool compact;
  final double scale;
  final double? maxWidth;

  /// On the picture (the floating window) rather than a bar.
  final bool overMedia;

  /// About how wide it lays out, for a row deciding what fits.
  static double widthFor({required bool compact, double scale = 1}) => (compact ? 44 : 150) * scale;

  @override
  Widget build(BuildContext context) {
    final label = context.localized.skipButtonLabel(segment.type.label(context));
    final glyph = Icon(Icons.skip_next_rounded, size: 20 * scale);
    final colors = overMedia ? onBarePicture(context) : null;
    // A secondary of the look, as the full player's skip is: tonal in
    // Classic, dark over the picture in the see-through looks.
    final button = LookButton(
      role: LookRole.secondary,
      overMedia: overMedia,
      fill: colors?.fill,
      content: colors?.content,
      border: colors?.border,
      onTap: onSkip,
      tooltip: compact ? label : null,
      height: 34 * scale,
      minWidth: 36 * scale,
      padding: EdgeInsets.symmetric(horizontal: (compact ? 8 : 14) * scale),
      child: compact
          ? glyph
          : DefaultTextStyle.merge(
              style: TextStyle(fontSize: 14 * scale),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  glyph,
                ],
              ),
            ),
    );
    return AnimatedOpacity(
      opacity: dimmed ? 0.45 : 1,
      duration: const Duration(milliseconds: 500),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth ?? double.infinity),
        child: button,
      ),
    );
  }
}

/// Whether [MinimizedSegmentSkip] has a button on offer right now, without
/// building it: for a row that has to make room for it. A select on the
/// position, so it only rebuilds what asks when the answer changes.
bool minimizedSegmentSkipOffered(WidgetRef ref) => ref.watch(_offeredProvider);

final _offeredProvider = Provider.autoDispose<bool>((ref) {
  final segments = ref.watch(playBackModel.select((value) => value?.mediaSegments));
  if (segments == null) return false;
  final position = ref.watch(mediaPlaybackProvider.select((value) => value.position));
  final segment = segments.atPosition(position);
  if (segment == null || segment.type == MediaSegmentType.outro) return false;
  final skipType = ref.watch(videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings[segment.type]));
  if (skipType == null || skipType == SegmentSkip.none) return false;
  if (segment.visibility(position) == SegmentVisibility.hidden) return false;
  return segment.end - position >= const Duration(seconds: 1);
});
