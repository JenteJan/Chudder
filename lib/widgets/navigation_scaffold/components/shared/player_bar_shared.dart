import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/screens/video_player/components/minimized_video_surfaces.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

class FloatingPlayerBarPreview extends ConsumerStatefulWidget {
  const FloatingPlayerBarPreview({
    super.key,
    this.ratio = 1.0,
    required this.showExpandButton,
    required this.onShowExpandButton,
    required this.openFullScreenPlayer,
    required this.child,
  });

  final double ratio;
  final bool showExpandButton;
  final ValueChanged<bool> onShowExpandButton;
  final VoidCallback openFullScreenPlayer;
  final Widget child;

  @override
  ConsumerState<FloatingPlayerBarPreview> createState() => _FloatingPlayerBarPreviewState();
}

class _FloatingPlayerBarPreviewState extends ConsumerState<FloatingPlayerBarPreview> {
  /// The thumbnail, signed in as the picture the full-screen player grows
  /// out of and shrinks back into.
  final GlobalKey _videoKey = GlobalKey(debugLabel: 'playerBarPreview');

  /// The corner it is signed in with, kept in step with the look's.
  double? _registered;

  @override
  void dispose() {
    MinimizedVideoSurfaces.unregister(_videoKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rounded as artwork is everywhere: a gentle corner, a little rounder in
    // glass. Clipped to the capsule's round end it was a pill that bent the
    // picture. No card under it any more: its edge and shadow drew a hard
    // black frame round the art.
    return LayoutBuilder(builder: (context, constraints) {
      final glass = ButtonLookData.of(context).look == ButtonLook.glass;
      final radius = glass ? 12.0 : 8.0;
      if (_registered != radius) {
        _registered = radius;
        MinimizedVideoSurfaces.register(_videoKey, radius: radius);
      }
      return _preview(context, BorderRadius.circular(radius), glass);
    });
  }

  Widget _preview(BuildContext context, BorderRadius radius, bool glass) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: AspectRatio(
        aspectRatio: widget.ratio,
        child: MouseRegion(
          onEnter: (_) => widget.onShowExpandButton(true),
          onExit: (_) => widget.onShowExpandButton(false),
          child: Tooltip(
            message: context.localized.playerExpand,
            waitDuration: const Duration(milliseconds: 500),
            // A card, as a still is: the remote's ring on it, and the veil
            // with the arrow comes up for the remote's selection as it does
            // for the mouse - it used to stay hidden from everything but a
            // pointer, so a pad had nothing to say what the thumbnail did.
            child: FocusButton(
              onTap: widget.openFullScreenPlayer,
              onFocusChanged: widget.onShowExpandButton,
              ringOnHover: true,
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    key: _videoKey,
                    borderRadius: radius,
                    // Blank while the big picture is on its way here (see
                    // videoPictureInFlightProvider); over a details page this
                    // bar sits above the player's route.
                    // A tone of the surface under art still loading, where
                    // the card's own colour used to show.
                    child: ColoredBox(
                      color: glass
                          ? Colors.white.withValues(alpha: 0.06)
                          : Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: Visibility(
                        visible: !ref.watch(videoPictureInFlightProvider),
                        maintainState: true,
                        maintainAnimation: true,
                        maintainSize: true,
                        child: widget.child,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: AnimatedOpacity(
                      opacity: widget.showExpandButton ? 1 : 0,
                      duration: const Duration(milliseconds: 125),
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: radius),
                        child: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white),
                      ),
                    ),
                  ),
                  // Glass edges its panes with a hairline; the art takes one
                  // too rather than a frame.
                  if (glass)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FloatingPlayerBarTitle extends StatelessWidget {
  const FloatingPlayerBarTitle({super.key, required this.title, required this.subtitle, this.onTap});

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // A row of the look, so it washes on hover and takes the remote's mark
    // like the controls beside it; the ink well it was had square corners
    // and no ring. The text takes the button's colour, so a lit spotlight
    // row reads dark on its light fill.
    return LookButton(
      role: LookRole.row,
      onTap: onTap,
      height: null,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Builder(
        builder: (context) {
          final colour = DefaultTextStyle.of(context).style.color;
          // Start-aligned: the button centres what it holds.
          return Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(color: colour),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Flexible(
                    child: Text(
                      subtitle,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colour?.withValues(alpha: colour.a * 0.65),
                      ),
                      maxLines: 1,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The player's progress line at the size of a minimized surface: the same
/// colours as the full player's bar - a faint track, the buffer, what has
/// played, and the media segments (intro, outro, ...) in their own colours on
/// top - and its knob where there is room for one.
class MinimizedProgressLine extends StatelessWidget {
  const MinimizedProgressLine({
    required this.position,
    required this.duration,
    this.buffer = Duration.zero,
    this.segments = const [],
    this.thickness = 2,
    this.knob = false,
    this.buffering = false,
    this.track,
    super.key,
  });

  final Duration position;
  final Duration duration;
  final Duration buffer;
  final List<MediaSegment> segments;
  final double thickness;

  /// Shown when the controls are up, the way the full player shows it.
  final bool knob;

  /// Loading: the track runs the full player's indeterminate line instead.
  final bool buffering;

  /// The unplayed track. Faint white by default, for a line over the picture;
  /// a bar on the app's own surface passes a tone of that surface instead.
  final Color? track;

  static const knobSize = 12.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Its own layer: it repaints with every position tick, and the bar or the
    // window round it need not.
    return RepaintBoundary(
      child: SizedBox(
        width: double.infinity,
        height: knob ? knobSize : thickness,
        child: CustomPaint(
          painter: _ProgressLinePainter(
            played: _fraction(position),
            buffered: _fraction(buffer),
            segments: [
              for (final segment in segments)
                (start: _fraction(segment.start), end: _fraction(segment.end), color: segment.type.color),
            ],
            thickness: thickness,
            knob: knob,
            track: track ?? Colors.white.withValues(alpha: 0.28),
            bufferColor: colors.primary.withValues(alpha: 0.45),
            playedColor: colors.primary,
          ),
          child: buffering
              ? Center(
                  child: LinearProgressIndicator(minHeight: thickness, backgroundColor: Colors.transparent),
                )
              : null,
        ),
      ),
    );
  }

  double _fraction(Duration value) {
    if (duration.inMilliseconds <= 0) return 0;
    return (value.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }
}

class _ProgressLinePainter extends CustomPainter {
  _ProgressLinePainter({
    required this.played,
    required this.buffered,
    required this.segments,
    required this.thickness,
    required this.knob,
    required this.track,
    required this.bufferColor,
    required this.playedColor,
  });

  final double played;
  final double buffered;
  final List<({double start, double end, Color color})> segments;
  final double thickness;
  final bool knob;
  final Color track;
  final Color bufferColor;
  final Color playedColor;

  @override
  void paint(Canvas canvas, Size size) {
    final top = (size.height - thickness) / 2;
    Rect span(double from, double to) => Rect.fromLTRB(size.width * from, top, size.width * to, top + thickness);
    final paint = Paint();
    canvas.drawRect(span(0, 1), paint..color = track);
    canvas.drawRect(span(0, buffered), paint..color = bufferColor);
    canvas.drawRect(span(0, played), paint..color = playedColor);
    for (final segment in segments) {
      canvas.drawRect(span(segment.start, segment.end), paint..color = segment.color);
    }
    if (knob) {
      final x = size.width < MinimizedProgressLine.knobSize
          ? size.width / 2
          : (size.width * played).clamp(
              MinimizedProgressLine.knobSize / 2,
              size.width - MinimizedProgressLine.knobSize / 2,
            );
      canvas.drawCircle(Offset(x, size.height / 2), MinimizedProgressLine.knobSize / 2, paint..color = playedColor);
    }
  }

  @override
  bool shouldRepaint(_ProgressLinePainter old) =>
      old.played != played ||
      old.buffered != buffered ||
      old.knob != knob ||
      old.thickness != thickness ||
      !listEquals(old.segments, segments) ||
      old.playedColor != playedColor;
}

/// How far in from each side the bar's progress line keeps, set by a bar
/// whose ends are round (glass's capsule): the line runs along the bottom,
/// and the round ends cut it off where they curve up.
class PlayerBarRoundEnds extends InheritedWidget {
  const PlayerBarRoundEnds({required this.inset, required super.child, super.key});

  final double inset;

  static double insetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerBarRoundEnds>()?.inset ?? 0;

  @override
  bool updateShouldNotify(PlayerBarRoundEnds oldWidget) => oldWidget.inset != inset;
}

/// The progress line along the bottom of the player bar. With a mouse it is a
/// scrubber as well: a click or a drag seeks, and the knob shows while the
/// pointer is on it. Touch leaves it to show where it is up to, as before -
/// a finger on that strip is more often the bar's own swipe.
class FloatingPlayerBarProgress extends ConsumerStatefulWidget {
  const FloatingPlayerBarProgress({super.key, required this.onSeek});

  final Future<void> Function(Duration) onSeek;

  @override
  ConsumerState<FloatingPlayerBarProgress> createState() => _FloatingPlayerBarProgressState();
}

class _FloatingPlayerBarProgressState extends ConsumerState<FloatingPlayerBarProgress> {
  Duration? _dragPosition;
  bool _hovering = false;

  Duration _at(double dx, double width, Duration duration) {
    final fraction = width <= 0 ? 0.0 : (dx / width).clamp(0.0, 1.0);
    return Duration(milliseconds: (duration.inMilliseconds * fraction).round());
  }

  Future<void> _seek(Duration position) async {
    setState(() => _dragPosition = position);
    await widget.onSeek(position);
    if (mounted) setState(() => _dragPosition = null);
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(
      mediaPlaybackProvider.select((s) => (position: s.position, duration: s.duration, buffer: s.buffer)),
    );
    final loading = ref.watch(playbackLoadingProvider);
    final segments = ref.watch(playBackModel.select((value) => value?.mediaSegments?.segments)) ?? const [];
    final position = _dragPosition ?? playback.position;
    final pointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;

    // Kept clear of a capsule's round ends, which cut the line off.
    final inset = PlayerBarRoundEnds.insetOf(context);
    if (inset > 0) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: _line(context, playback, segments, position, pointer, loading: loading),
      );
    }
    return _line(context, playback, segments, position, pointer, loading: loading);
  }

  Widget _line(
    BuildContext context,
    ({Duration position, Duration duration, Duration buffer}) playback,
    List<MediaSegment> segments,
    Duration position,
    bool pointer, {
    required bool loading,
  }) {
    final line = MinimizedProgressLine(
      position: position,
      duration: playback.duration,
      buffer: playback.buffer,
      segments: segments,
      buffering: loading,
      thickness: 4,
      knob: pointer && (_hovering || _dragPosition != null),
      track: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.18),
    );
    if (!pointer) {
      return SizedBox(
        height: 8,
        child: Align(alignment: Alignment.bottomCenter, child: line),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => _seek(_at(details.localPosition.dx, width, playback.duration)),
            onHorizontalDragStart: (details) =>
                setState(() => _dragPosition = _at(details.localPosition.dx, width, playback.duration)),
            onHorizontalDragUpdate: (details) =>
                setState(() => _dragPosition = _at(details.localPosition.dx, width, playback.duration)),
            onHorizontalDragEnd: (_) {
              final target = _dragPosition;
              if (target != null) _seek(target);
            },
            onHorizontalDragCancel: () => setState(() => _dragPosition = null),
            child: SizedBox(
              height: MinimizedProgressLine.knobSize,
              child: Center(child: line),
            ),
          ),
        );
      },
    );
  }
}

/// The square of every icon control on a minimized surface - the window, the
/// video bar, the music bar - and the glyph in it: the size a
/// [PlayerIconButton] of the default glyph takes, which is what the pieces the
/// surfaces share with the full player (cast, volume, SyncPlay) come out at,
/// so a row of them is one size.
const double minimizedButtonSize = 40;
const double minimizedIconSize = 24;

/// The square of an icon control on a bar (the app's surface, not the
/// picture): [minimizedButtonSize], but in glass a control with a capsule of
/// its own takes the full player's capsule size, as the bars' cast, volume
/// and SyncPlay (the full player's own controls) do - a row of 40s with three
/// 44s in it was the odd mix it had.
double minimizedBarButtonSize(BuildContext context) =>
    playerControlCapsule(context) ? playerIconSide(context, minimizedIconSize) : minimizedButtonSize;

/// What one icon control takes in a bar's row: its square and the gap glass
/// keeps between capsules (bare ones keep a little room of their own).
double minimizedBarStride(BuildContext context) => minimizedBarButtonSize(context) + playerControlGap(context, 4);

/// The seconds the skips go back and forward by: the user's own settings, the
/// server's defaults (10 back, 30 on) without them. [listen] for a button
/// that shows the number.
int playerSkipSeconds(WidgetRef ref, {required bool forward, bool listen = false}) {
  final settings = listen
      ? ref.watch(userProvider.select((value) => value?.userSettings))
      : ref.read(userProvider.select((value) => value?.userSettings));
  return forward ? (settings?.skipForwardDuration.inSeconds ?? 30) : (settings?.skipBackDuration.inSeconds ?? 10);
}

/// The wheel over the picture turns the volume a step; a sideways scroll
/// does nothing. A list under the pointer takes the wheel first.
void turnVolumeByWheel(WidgetRef ref, PointerEvent event) {
  if (event is! PointerScrollEvent) return;
  final Offset(:dx, :dy) = event.scrollDelta;
  if (dy == 0 || dx.abs() > dy.abs()) return;
  GestureBinding.instance.pointerSignalResolver.register(event, (_) {
    if (ref.context.mounted) ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(dy > 0 ? -5 : 5);
  });
}

/// A plain icon control of a minimized surface - the bars, the floating
/// window, the music player, the live TV controls - drawn the way the chosen
/// button look draws one. Under a [PlayerControlPlace] (the window, the bars)
/// it is drawn exactly as the full player's [PlayerIconButton] is - its own
/// glass capsule, or bare inside a [MinimizedControlGroup] - so the controls
/// those surfaces build and the ones they share with the full player (cast,
/// volume) match; elsewhere nothing is behind it until hovered or landed on.
/// [size] is the square it takes.
///
/// [overMedia] is for one on the picture (the window, live TV), where it stays
/// white and the glass look may frost what is behind. [color] is a colour of
/// the glyph's own that means something (next lit for the credits, the red
/// heart). [selected] is a setting that is on - shuffle, repeat - shown the
/// look's way: the accent in Classic, filled in Glass, tinted in Spotlight.
class MinimizedIconButton extends StatelessWidget {
  const MinimizedIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = minimizedButtonSize,
    this.iconSize,
    this.overMedia = false,
    this.color,
    this.selected = false,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double? iconSize;
  final bool overMedia;
  final Color? color;
  final bool selected;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final inPlayer = PlayerControlPlace.maybeOf(context) != null;
    var content = color ?? (inPlayer ? playerControlContent(context, overMedia: overMedia) : null);
    Color? fill;
    if (selected) {
      if (look.look == ButtonLook.classic) {
        content = color ?? Theme.of(context).colorScheme.primary;
      } else {
        fill = look.selectedFill;
        content = look.selectedContent;
      }
    }
    // Nothing to press: the look's button dims itself and drops out of the
    // remote's way. This used to dim it a second time on top, so a disabled
    // previous read as all but gone beside a disabled cast.
    // On a bar (not the picture) glass gives the control a capsule of its own,
    // the full player's size for one - the side the bars' cast, volume and
    // SyncPlay come out at, and the transport's capsule beside them.
    final side = size == minimizedButtonSize && inPlayer && !overMedia ? minimizedBarButtonSize(context) : size;
    return LookButton(
      role: inPlayer ? playerControlRole(context) : LookRole.plain,
      overMedia: overMedia,
      width: side,
      height: side,
      padding: EdgeInsets.zero,
      tooltip: tooltip,
      fill: fill,
      content: content,
      focusNode: focusNode,
      autofocus: autofocus,
      onTap: onPressed,
      child: iconSize == null ? icon : IconTheme.merge(data: IconThemeData(size: iconSize), child: icon),
    );
  }
}

/// The transport of a minimized surface - previous, the skips, play, next -
/// grouped as the full player groups its own: in glass one capsule with the
/// controls bare inside it, in the other looks only the row.
///
/// On the picture (the window) it is the full player's [PlayerControlGroup]
/// itself. Off it (the bars, on the app's own surface) that group's dark pane
/// would be a dark slab on a light theme's bar, so the same capsule is drawn
/// in the look's own see-through fill and hairline instead.
class MinimizedControlGroup extends StatelessWidget {
  const MinimizedControlGroup({required this.children, this.spacing = 0, this.inset = 5, super.key});

  final List<Widget> children;
  final double spacing;

  /// The capsule's room round the controls in glass, off the picture. A bar
  /// keeps it small, so the capsule stands as tall as the capsules beside it.
  final double inset;

  /// What the capsule adds round the row in glass, for a row deciding what
  /// fits: its [inset] on each side.
  static double extraWidth(BuildContext context, {double inset = 5}) =>
      ButtonLookData.of(context).look == ButtonLook.glass ? inset * 2 : 0;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final place = PlayerControlPlace.of(context);
    if (place.overMedia || look.look != ButtonLook.glass) {
      return PlayerControlGroup(spacing: spacing, children: children);
    }
    final row = PlayerControlPlace(
      overMedia: false,
      grouped: true,
      child: Row(mainAxisSize: MainAxisSize.min, spacing: spacing, children: children),
    );
    // Behind, not round: the focused control grows and glows a little past
    // the capsule's edge, and a clip would cut that off.
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.all(Radius.circular(999)),
              color: look.secondaryFill,
              border: look.secondaryBorder == null ? null : Border.all(color: look.secondaryBorder!),
            ),
          ),
        ),
        Padding(padding: EdgeInsets.all(inset), child: row),
      ],
    );
  }
}

/// The transport's run of [kept] - the children of [transport] that a row
/// kept, next to each other - drawn as one [MinimizedControlGroup], the rest
/// of the row around it as it was.
List<Widget> groupTransport(List<Widget> kept, Set<Widget> transport, {double inset = 5}) {
  final first = kept.indexWhere(transport.contains);
  if (first < 0) return kept;
  final last = kept.lastIndexWhere(transport.contains);
  // Play on its own (a phone has no skips) is not a group: a capsule round
  // the one button only drew a ring around it.
  if (first == last) return kept;
  return [
    ...kept.take(first),
    MinimizedControlGroup(inset: inset, children: kept.sublist(first, last + 1)),
    ...kept.skip(last + 1),
  ];
}

/// An item action (favourite, stop) as one of a minimized surface's icon
/// controls, its label for the tooltip - the same control as its neighbours
/// rather than the action's own icon button.
Widget minimizedActionButton(ItemActionButton action, {double size = minimizedButtonSize, bool overMedia = false}) {
  final label = action.label;
  final run = action.action;
  return MinimizedIconButton(
    tooltip: label is Text ? label.data : null,
    size: size,
    overMedia: overMedia,
    onPressed: run == null ? null : () => run(),
    icon: action.icon ?? const SizedBox.shrink(),
  );
}

/// The full player's -10 / +30 button at a minimized surface's size: the
/// same turning arrow with the seconds inside it.
class MinimizedSeekButton extends ConsumerWidget {
  const MinimizedSeekButton({
    required this.forward,
    this.size = minimizedIconSize,
    this.overMedia = false,
    super.key,
  });

  final bool forward;

  /// The glyph's size; the button is a little larger, as an icon button is.
  final double size;
  final bool overMedia;

  /// The square a [PlayerIconButton] of the glyph takes, so the transport
  /// and the controls round it are one size.
  static double widthFor(double size) => math.max(minimizedButtonSize, size + 16);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seconds = playerSkipSeconds(ref, forward: forward, listen: true);
    final glyph = Icon(IconsaxPlusBroken.refresh, size: size);
    return MinimizedIconButton(
      tooltip: forward ? context.localized.seekForward : context.localized.seekBack,
      size: widthFor(size),
      overMedia: overMedia,
      onPressed: () => seekMinimized(ref, forward ? seconds : -seconds),
      icon: Stack(
        alignment: Alignment.center,
        children: [
          forward ? Transform.flip(flipX: true, child: glyph) : glyph,
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              forward ? '$seconds' : '-$seconds',
              style: TextStyle(fontSize: (size * 0.27).clamp(7.0, 12.0), fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// Seeks [seconds] from where playback is, through the path that tells a
/// SyncPlay group.
void seekMinimized(WidgetRef ref, int seconds) {
  final playback = ref.read(mediaPlaybackProvider);
  final target = (playback.position + Duration(seconds: seconds));
  final clamped = target < Duration.zero ? Duration.zero : (target > playback.duration ? playback.duration : target);
  ref.read(videoPlayerProvider.notifier).userSeek(clamped);
}

/// The full player's previous / next episode button at a minimized surface's
/// size, with the same glyphs.
class MinimizedStepButton extends ConsumerWidget {
  const MinimizedStepButton({
    required this.next,
    this.size = minimizedIconSize,
    this.highlight = false,
    this.overMedia = false,
    super.key,
  });

  final bool next;
  final double size;

  /// Lit during the credits, the same "next episode is ready" cue the full
  /// player's card gives.
  final bool highlight;
  final bool overMedia;

  static double widthFor(double size) => MinimizedSeekButton.widthFor(size);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(playBackModel.select((value) => next ? value?.nextVideo : value?.previousVideo));
    final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering));
    final name = target == null ? null : target.detailedName(context.localized) ?? target.title;
    final label = next ? context.localized.nextVideo : context.localized.prevVideo;
    void step() {
      final player = ref.read(videoPlayerProvider);
      next ? player.loadNextVideo() : player.loadPreviousVideo();
    }

    return MinimizedIconButton(
      tooltip: name == null ? label : (next ? "${context.localized.upNext}: $name" : name),
      size: widthFor(size),
      overMedia: overMedia,
      color: highlight ? Theme.of(context).colorScheme.primary : null,
      onPressed: target != null && !buffering ? step : null,
      icon: Icon(next ? IconsaxPlusLinear.next : IconsaxPlusLinear.previous, size: size),
    );
  }
}

/// One control of a minimized surface, for [shedControls].
class ShedControl {
  const ShedControl({required this.width, required this.priority, required this.child, this.menuEntry, this.group});

  /// About how wide it lays out.
  final double width;

  /// Lower stays longer. Zero never goes.
  final int priority;
  final Widget child;

  /// Where it goes in the ⋯ menu once there is no room for it; without one it
  /// is only a readout and simply leaves.
  final ItemActionButton? menuEntry;

  /// Controls with the same group come and go together (-10 with +30).
  final Object? group;
}

/// Sheds what does not fit in [available], rarest first, the way a narrow
/// full player does: what stays keeps its place in the row, and what goes
/// with a menu entry is handed back for the ⋯ menu, which takes
/// [overflowWidth] of the row once there is anything in it.
({List<Widget> kept, List<ItemActionButton> menu}) shedControls(
  List<ShedControl> controls,
  double available, {
  double overflowWidth = 40,
}) {
  final total = controls.fold(0.0, (sum, control) => sum + control.width);
  if (total <= available) return (kept: [for (final c in controls) c.child], menu: const []);

  var room = available - overflowWidth;
  final kept = <ShedControl>{};
  final byPriority = [...controls]..sort((a, b) => a.priority.compareTo(b.priority));
  final settled = <ShedControl>{};
  for (final control in byPriority) {
    if (settled.contains(control)) continue;
    final together = control.group == null
        ? [control]
        : controls.where((other) => other.group == control.group).toList();
    settled.addAll(together);
    final width = together.fold(0.0, (sum, c) => sum + c.width);
    if (control.priority == 0 || width <= room) {
      room -= width;
      kept.addAll(together);
    }
  }
  return (
    kept: [
      for (final c in controls)
        if (kept.contains(c)) c.child,
    ],
    menu: [
      for (final c in controls)
        if (!kept.contains(c) && c.menuEntry != null) c.menuEntry!,
    ],
  );
}

/// The ⋯ of a minimized surface: everything its row had no room for.
class MinimizedOverflowButton extends StatefulWidget {
  const MinimizedOverflowButton({
    required this.entries,
    this.size = minimizedIconSize,
    this.buttonSize = minimizedButtonSize,
    this.color,
    this.overMedia = false,
    this.onMenuVisible,
    super.key,
  });

  final List<ItemActionButton> entries;

  /// Told when the menu opens and closes: a window that hides its controls
  /// when the pointer leaves keeps them up while the menu is open over it
  /// (the menu took the pointer, and the window dropped the menu with them).
  final ValueChanged<bool>? onMenuVisible;

  /// The glyph's size, and the square the button takes.
  final double size;
  final double buttonSize;
  final Color? color;
  final bool overMedia;

  @override
  State<MinimizedOverflowButton> createState() => _MinimizedOverflowButtonState();
}

class _MinimizedOverflowButtonState extends State<MinimizedOverflowButton> {
  final FocusNode _anchor = FocusNode(debugLabel: 'minimizedOverflow');
  final FocusNode _first = FocusNode(debugLabel: 'minimizedOverflowFirst');

  @override
  void dispose() {
    _anchor.dispose();
    _first.dispose();
    super.dispose();
  }

  void _toggle(MenuController controller) {
    if (controller.isOpen) {
      controller.close();
      return;
    }
    // Opened by the remote (or the keyboard) the selection goes into the
    // menu, as a sheet's would; it used to stay on the ⋯ with the menu open
    // and nothing to say how to reach it. A click leaves it where it is.
    final byKey = _anchor.hasPrimaryFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    controller.open();
    if (byKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _first.context != null) _first.requestFocus();
      });
    }
  }

  // A MenuAnchor, not a PopupMenuButton: the floating window and the bar
  // over a details page sit in an overlay above the router, where a popup
  // menu finds no Navigator to open on and the ⋯ did nothing. The anchor needs
  // only that overlay, and draws above the window.
  @override
  Widget build(BuildContext context) {
    // The menu is a panel of the app's, not of the picture: its entries take
    // the app's theme, not the white the window's controls are drawn in -
    // white words on a light theme's menu could not be read.
    final menuTheme = MediaControlsTheme.appThemeOf(context);
    return MenuAnchor(
      childFocusNode: _anchor,
      onOpen: () => widget.onMenuVisible?.call(true),
      onClose: () => widget.onMenuVisible?.call(false),
      // An overlay of its own cannot frost: glass takes its pane without the
      // blur - over the picture the see-through one the player's panels use.
      style: LookPanel.anchorMenuStyle(menuTheme, overVideo: widget.overMedia),
      menuChildren: [
        for (final (index, entry) in widget.entries.indexed)
          Theme(
            data: menuTheme,
            child: MenuItemButton(
              focusNode: index == 0 ? _first : null,
              leadingIcon: entry.icon,
              onPressed: entry.action,
              style: ButtonStyle(
                backgroundColor: entry.backgroundColor == null ? null : WidgetStatePropertyAll(entry.backgroundColor),
                foregroundColor: entry.foregroundColor == null ? null : WidgetStatePropertyAll(entry.foregroundColor),
                iconColor: entry.foregroundColor == null ? null : WidgetStatePropertyAll(entry.foregroundColor),
              ),
              child: entry.label,
            ),
          ),
      ],
      builder: (context, controller, _) => MinimizedIconButton(
        tooltip: context.localized.moreOptions,
        color: widget.color,
        size: widget.buttonSize,
        overMedia: widget.overMedia,
        focusNode: _anchor,
        onPressed: () => _toggle(controller),
        icon: Icon(IconsaxPlusLinear.more, size: widget.size),
      ),
    );
  }
}

/// Controls drawn on the picture - the floating window's, live TV's: white
/// whatever the app's own theme, with the look's marks made for a dark
/// picture (a white ring with a black edge, a white wash), and the look's
/// Material buttons restyled to match. [appThemeOf] still hands panels that
/// open from here (a menu) the app's own theme.
class MediaControlsTheme extends StatelessWidget {
  const MediaControlsTheme({required this.child, super.key});

  final Widget child;

  /// The theme outside the nearest [MediaControlsTheme], or the theme here
  /// when there is none.
  static ThemeData appThemeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppTheme>()?.theme ?? Theme.of(context);

  // One derived theme per app theme: built fresh each time, it never equalled
  // the last one, so every Theme.of below rebuilt on each playback tick.
  static final _derived = Expando<ThemeData>('MediaControlsTheme');

  /// [theme] made for controls on the picture.
  static ThemeData of(ThemeData theme) => _derived[theme] ??= _build(theme);

  static ThemeData _build(ThemeData theme) {
    final look = theme.extension<ButtonLookData>()?.look ?? ButtonLook.classic;
    final scheme = theme.colorScheme.copyWith(onSurface: Colors.white, onSurfaceVariant: Colors.white);
    final styled = applyButtonLook(
      theme.copyWith(colorScheme: scheme, iconTheme: theme.iconTheme.copyWith(color: Colors.white)),
      look,
    );
    final marks = ButtonLookData.forLook(look, scheme.copyWith(brightness: Brightness.dark, surface: Colors.black));
    return styled.copyWith(extensions: [...styled.extensions.values.where((e) => e is! ButtonLookData), marks]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _AppTheme(
      theme: appThemeOf(context),
      child: Theme(
        data: of(theme),
        child: IconTheme.merge(data: const IconThemeData(color: Colors.white), child: child),
      ),
    );
  }
}

class _AppTheme extends InheritedWidget {
  const _AppTheme({required this.theme, required super.child});

  final ThemeData theme;

  @override
  bool updateShouldNotify(_AppTheme oldWidget) => theme != oldWidget.theme;
}

/// The volume as an entry in a minimized surface's ⋯, once its button has no
/// room: it opens the level to set, not only a mute - the slider in a sheet,
/// its mute button beside it.
ItemActionButton minimizedVolumeEntry(BuildContext context, double volume) => ItemActionButton(
  label: Text(context.localized.playerVolume),
  icon: Icon(volumeIcon(volume)),
  action: () => showVolumeSheet(context),
);

/// The volume slider on its own, the way the chrome opens its sheets: the
/// player's side panel from the player, the app's bottom sheet elsewhere.
Future<void> showVolumeSheet(BuildContext context) => showChromeSheet(
  context,
  name: 'player-volume',
  header: (showClose) => PlayerSidePanelHeader(
    title: context.localized.playerVolume,
    subtitle: '',
    showClose: showClose,
  ),
  child: const Padding(
    padding: EdgeInsets.fromLTRB(12, 4, 20, 20),
    child: VideoVolumeSlider(stretch: true),
  ),
);
