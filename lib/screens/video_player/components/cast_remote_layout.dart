import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// The player's screen while the video plays on another device.
///
/// Nothing is playing under it, so it is not an overlay that fades over a
/// picture: it is a remote. A still from what is on the TV, what it is, where
/// it is up to, and every control at hand - the subtitle and audio choices
/// too, which on a phone the overlay folds away into its options sheet and
/// which are what people reach for most while casting.
///
/// Held upright it stacks; lying down, or on a desk, the still takes the left
/// and the controls the right. The caller hands in the controls themselves, so
/// they keep the player's own behaviour - its remote steering, the scrubber
/// walk, SyncPlay routing.
class CastRemoteLayout extends StatelessWidget {
  static const retryKey = Key('CastRemoteRetry');

  const CastRemoteLayout({
    required this.deviceName,
    required this.title,
    required this.progress,
    required this.transport,
    required this.trackButtons,
    required this.volume,
    required this.onMinimize,
    required this.onDevice,
    this.subtitle,
    this.onTitle,
    this.still,
    this.stillOverlay,
    this.problem,
    this.onRetry,
    this.topTrailing = const [],
    this.onPullStart,
    this.onPullUpdate,
    this.onPullEnd,
    super.key,
  });

  /// A drag down from the still, or anywhere above it, held upright: the
  /// player's pull toward the bar, as on the video held upright. Null where
  /// there is nothing to pull to (a television) or no touch to pull with.
  final VoidCallback? onPullStart;
  final GestureDragUpdateCallback? onPullUpdate;

  /// Null details: the drag was cancelled.
  final void Function(DragEndDetails? details)? onPullEnd;

  final String? deviceName;
  final String title;
  final String? subtitle;

  /// Opens the page of what plays; null where there is none to go to.
  final VoidCallback? onTitle;
  final ImageData? still;

  /// Laid over the still's corner: the skip-intro button, where the eye
  /// already is.
  final Widget? stillOverlay;

  /// Why the device plays nothing, said over the still; null when all is
  /// well. [onRetry] sends the item once more.
  final String? problem;
  final VoidCallback? onRetry;

  /// The scrubber with its clock.
  final Widget progress;

  /// Previous, back, play/pause, forward, next - in that order, any missing.
  final List<Widget> transport;

  /// The setting buttons - subtitles, audio, quality, episodes, queue, more -
  /// as `PlayerValueButton`s, stacked (see [RemoteControlsPanel.stackedFor])
  /// when the remote is upright.
  final List<Widget> trackButtons;

  /// The TV's volume, or null where it cannot be set from here.
  final Widget? volume;

  final VoidCallback? onMinimize;

  /// Opens the device sheet: switch, or stop casting.
  final VoidCallback onDevice;

  /// SyncPlay and stop, beside the device.
  final List<Widget> topTrailing;

  /// Wide enough to set the still beside the controls rather than above.
  static bool sideBySide(Size size) => size.width > size.height && size.width >= 640;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);

    final picture = _Still(still: still, overlay: stillOverlay, problem: problem, onRetry: onRetry);
    final wide = sideBySide(size);
    final pull = !wide && onPullStart != null && onPullUpdate != null && onPullEnd != null;
    Widget layout(Key? controlsKey) {
      final controls = RemoteControlsPanel(
        key: controlsKey,
        title: title,
        subtitle: subtitle,
        onTitle: onTitle,
        progress: progress,
        transport: transport,
        trackButtons: trackButtons,
        volume: volume,
        stacked: !wide,
      );

      final padding = MediaQuery.paddingOf(context);
      return ColoredBox(
        color: theme.colorScheme.surface,
        child: Padding(
          padding: EdgeInsets.only(left: padding.left, right: padding.right, top: padding.top, bottom: padding.bottom),
          child: Column(
            children: [
              _TopBar(
                deviceName: deviceName,
                onMinimize: onMinimize,
                onDevice: onDevice,
                trailing: topTrailing,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final body = wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(flex: 11, child: picture),
                              const SizedBox(width: 32),
                              Expanded(flex: 9, child: controls),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              picture,
                              const SizedBox(height: 20),
                              controls,
                            ],
                          );
                    // Scrolls rather than overflows on a phone on its side or a
                    // short window; centred when there is room to spare.
                    return SingleChildScrollView(
                      padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 20, vertical: 12),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: constraints.maxHeight - 24),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: wide ? 1280 : 560),
                            child: body,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!pull) return layout(null);
    return _PullDownArea(
      onStart: onPullStart!,
      onUpdate: onPullUpdate!,
      onEnd: onPullEnd!,
      builder: layout,
    );
  }
}

/// Takes a drag down that starts above the controls - on the still, the top
/// bar or the room between - as the pull; one that starts on the controls is
/// left to them.
class _PullDownArea extends StatefulWidget {
  const _PullDownArea({
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.builder,
  });

  final VoidCallback onStart;
  final GestureDragUpdateCallback onUpdate;
  final void Function(DragEndDetails? details) onEnd;

  /// The layout, with this key on its controls.
  final Widget Function(Key controlsKey) builder;

  @override
  State<_PullDownArea> createState() => _PullDownAreaState();
}

class _PullDownAreaState extends State<_PullDownArea> {
  final _controlsKey = GlobalKey(debugLabel: 'castRemoteControls');
  bool _pulling = false;

  bool _aboveControls(Offset global) {
    final box = _controlsKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    return global.dy < box.localToGlobal(Offset.zero).dy;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (details) {
        _pulling = _aboveControls(details.globalPosition);
        if (_pulling) widget.onStart();
      },
      onVerticalDragUpdate: (details) {
        if (_pulling) widget.onUpdate(details);
      },
      onVerticalDragEnd: (details) {
        if (_pulling) widget.onEnd(details);
        _pulling = false;
      },
      onVerticalDragCancel: () {
        if (_pulling) widget.onEnd(null);
        _pulling = false;
      },
      child: widget.builder(_controlsKey),
    );
  }
}

/// What it is, where it is up to, and every control: the body of the cast
/// remote, and of the phone player held upright, under its video.
///
/// The setting buttons are one row with nothing behind them, as everywhere in
/// the player: [stacked] (upright) shares the width out evenly with each
/// button's value under its icon, the icons on one line whether or not a
/// button has a value; otherwise they sit side by side in the middle, and
/// scroll sideways rather than wrap onto a second line when they run out of
/// room.
class RemoteControlsPanel extends StatelessWidget {
  const RemoteControlsPanel({
    required this.title,
    required this.progress,
    required this.transport,
    required this.trackButtons,
    this.subtitle,
    this.onTitle,
    this.volume,
    this.stacked,
    super.key,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onTitle;
  final Widget progress;

  /// Previous, back, play/pause, forward, next.
  final List<Widget> transport;

  /// `PlayerValueButton`s, built with the same [stacked] as this panel.
  final List<Widget> trackButtons;
  final Widget? volume;

  /// Value under icon, the upright layout. Left out it follows the screen:
  /// see [stackedFor].
  final bool? stacked;

  /// Whether the buttons in a panel here should be stacked: anywhere the cast
  /// remote does not set its still beside the controls - a phone upright, a
  /// narrow window.
  static bool stackedFor(BuildContext context) => !CastRemoteLayout.sideBySide(MediaQuery.sizeOf(context));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final upright = stacked ?? stackedFor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: PlayerTitleLink(
            onTap: onTitle,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: upright
                  ? theme.textTheme.titleLarge?.copyWith(fontSize: 21, fontWeight: FontWeight.bold)
                  : theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (subtitle != null && subtitle!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (upright ? theme.textTheme.bodyMedium : theme.textTheme.titleMedium)
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 16),
        progress,
        const SizedBox(height: 8),
        // Together round play, as on the bars: spread across the panel the
        // skips sat far out on their own. Glass gathers them into the one
        // capsule the player's transport has.
        if (ButtonLookData.of(context).look == ButtonLook.glass)
          Center(child: PlayerControlGroup(spacing: 6, children: transport))
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 16,
            children: transport,
          ),
        const SizedBox(height: 16),
        if (upright)
          // Each the same share of the width, filled, a little apart: glass's
          // capsules sat as wide as their words, the labelled ones touching
          // and the bare ones narrow. Onto two lines where a share would be
          // too narrow for its words.
          PlayerValueRow(spacing: 6, children: trackButtons)
        else
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: playerControlGap(context, 4),
                  children: trackButtons,
                ),
              ),
            ),
          ),
        if (volume != null) ...[
          const SizedBox(height: 12),
          volume!,
        ],
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.deviceName, required this.onMinimize, required this.onDevice, required this.trailing});

  final String? deviceName;
  final VoidCallback? onMinimize;
  final VoidCallback onDevice;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          if (onMinimize != null)
            PlayerIconButton(
              tooltip: context.localized.playerMinimize,
              onPressed: onMinimize,
              icon: const Icon(IconsaxPlusLinear.arrow_down, size: 24),
            ),
          const SizedBox(width: 4),
          // The device as a plain icon and name, like every setting in the
          // player: pressing it switches device or stops casting.
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: PlayerValueButton(
                icon: Icon(Icons.cast_connected_rounded, color: theme.colorScheme.primary),
                label: context.localized.playerCast,
                value: _short(deviceName ?? ''),
                onPressed: onDevice,
              ),
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, spacing: playerControlGap(context), children: trailing),
        ],
      ),
    );
  }
}

/// The button sets its value on one unbroken line; a TV that calls itself
/// "Living room television (Samsung 7 Series 55)" is cut short here instead.
String _short(String name, {int max = 28}) => name.length <= max ? name : '${name.substring(0, max - 1).trimRight()}…';

class _Still extends StatelessWidget {
  const _Still({required this.still, required this.overlay, this.problem, this.onRetry});

  final String? problem;
  final VoidCallback? onRetry;

  final ImageData? still;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
            if (still != null)
              FladderImage(image: still, fit: BoxFit.cover)
            else if (problem == null)
              Icon(Icons.cast_connected_rounded, size: 48, color: theme.colorScheme.onSurfaceVariant),
            if (problem != null)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.72),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 12,
                    children: [
                      Flexible(
                        child: Text(
                          problem!,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(color: Colors.white),
                        ),
                      ),
                      if (onRetry != null)
                        LookButton(
                          key: CastRemoteLayout.retryKey,
                          role: LookRole.primary,
                          icon: const Icon(IconsaxPlusLinear.refresh),
                          autofocus: true,
                          overMedia: true,
                          onTap: onRetry,
                          child: Text(context.localized.retry),
                        ),
                    ],
                  ),
                ),
              )
            else if (overlay != null)
              Align(
                alignment: Alignment.bottomRight,
                child: Padding(padding: const EdgeInsets.all(12), child: overlay),
              ),
          ],
        ),
      ),
    );
  }
}

/// The upright player's setting buttons - icon over value - each an equal
/// share of the width, on one line while a share leaves room for its words,
/// on two (or more) even lines once it would not: a small phone, or a phone
/// set to large text, squeezed them until the words were cut to nothing.
class PlayerValueRow extends StatelessWidget {
  const PlayerValueRow({required this.children, this.spacing = 6, this.runSpacing = 8, super.key});

  final List<Widget> children;
  final double spacing;
  final double runSpacing;

  /// The narrowest a button may be: an icon with a short word under it, at the
  /// text size the phone is set to.
  static double minShare(BuildContext context) => MediaQuery.textScalerOf(context).scale(56);

  /// How many lines [count] buttons take in [width].
  static int linesFor(int count, double width, double minShare, double spacing) {
    if (count == 0) return 0;
    final perLine = ((width + spacing) / (minShare + spacing)).floor().clamp(1, count);
    return (count / perLine).ceil();
  }

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final min = minShare(context);
    return LayoutBuilder(builder: (context, constraints) {
      final lines = linesFor(children.length, constraints.maxWidth, min, spacing);
      // As even as they go: six on two lines is three and three, not five and one.
      final perLine = (children.length / lines).ceil();
      Widget line(List<Widget> buttons) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: spacing,
            children: [
              for (final button in buttons) Expanded(child: button),
              // The last line keeps the others' columns.
              for (var i = buttons.length; i < perLine; i++) const Expanded(child: SizedBox.shrink()),
            ],
          );
      if (lines == 1) return line(children);
      return Column(
        mainAxisSize: MainAxisSize.min,
        spacing: runSpacing,
        children: [
          for (var start = 0; start < children.length; start += perLine)
            line(children.sublist(start, (start + perLine).clamp(0, children.length))),
        ],
      );
    });
  }
}
