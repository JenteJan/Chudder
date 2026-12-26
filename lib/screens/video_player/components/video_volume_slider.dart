import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart' show showVolumeSheet;
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

class VideoVolumeSlider extends ConsumerStatefulWidget {
  final double? width;

  /// Called whenever the user touches the control — including hovering the
  /// collapsed one, which is what keeps the player's chrome from fading out
  /// from under an open slider.
  final Function()? onChanged;

  /// Shows the mute button alone and unrolls the slider upwards, over the
  /// video, while the pointer is on it. Only worth doing where the row cannot
  /// spare the 180px the slider takes lying down — laid out inline in a narrow
  /// window it pushed the full-screen button off the edge.
  final bool collapsed;

  /// Fires as the unrolled panel opens and closes. The panel floats in the
  /// app's overlay, above whatever chrome placed this button, so the chrome
  /// stops seeing the pointer and would otherwise fade out from under it.
  final Function(bool open)? onPanelVisible;

  /// Holds the panel open regardless of the pointer.
  ///
  /// A remote has no pointer to hover with, so the collapsed control had no way
  /// to unroll: focus landed on it and nothing happened. Set while it holds
  /// focus, the slider is up for as long as it is the selected control.
  final bool forceOpen;

  /// Takes the whole width it is given, the slider growing into it: the cast
  /// remote's row, where the volume is the TV's and wants a proper track.
  final bool stretch;

  const VideoVolumeSlider({
    this.stretch = false,
    this.width,
    this.onChanged,
    this.collapsed = false,
    this.forceOpen = false,
    this.onPanelVisible,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoVolumeSliderState();
}

class _VideoVolumeSliderState extends ConsumerState<VideoVolumeSlider> {
  bool sliderActive = false;
  bool mouseHovering = false;

  final LayerLink _link = LayerLink();
  final OverlayPortalController _panel = OverlayPortalController();

  /// Tracked apart because the pointer crosses between the two: the panel
  /// floats in the app's overlay, not inside the button.
  bool _onButton = false;
  bool _onPanel = false;

  void onPointerScroll(PointerScrollEvent event) {
    // Not gated on [mouseHovering]: a Listener only ever sees signals over its
    // own subtree, so the pointer being there is already established - and the
    // unrolled panel sits in the app's overlay, where the button's MouseRegion
    // never fires and that flag stays false.
    if (sliderActive) return;
    if (ref.read(volumeControlProvider) == RemoteVolumeControl.steps) return _stepVolume(event.scrollDelta.dy > 0 ? -1 : 1);
    final volume = ref.read(videoPlayerSettingsProvider).internalVolume;
    // 5 per notch of a wheel, as everywhere in the player.
    final delta = event.scrollDelta.dy / 100.0 * 5;
    final newVolume = (volume - delta).clamp(0.0, ref.read(videoPlayerSettingsProvider.notifier).maxVolume);
    _setVolume(newVolume);
  }

  /// A trackpad scroll arrives as a pan, not a wheel signal, so the wheel
  /// handler never saw it and two fingers on the volume button did nothing on
  /// a Mac. Fingers moving up turn the volume up, the way the slider itself
  /// runs; the pan is in pixels rather than wheel notches, hence its own scale.
  void onPointerPan(PointerPanZoomUpdateEvent event) {
    if (sliderActive) return;
    final volume = ref.read(videoPlayerSettingsProvider).internalVolume;
    final newVolume =
        (volume - event.panDelta.dy * 0.33).clamp(0.0, ref.read(videoPlayerSettingsProvider.notifier).maxVolume);
    _setVolume(newVolume);
  }

  /// The wheel sets the volume anywhere the control is, the floating panel
  /// included - which needs its own listener, being a separate subtree.
  Widget _scrollable(Widget child) => Listener(
        // Registered, so the player's own wheel-for-volume underneath leaves
        // this one to it instead of stepping the volume a second time.
        onPointerSignal: (signal) {
          if (signal is PointerScrollEvent) {
            GestureBinding.instance.pointerSignalResolver.register(signal, (resolved) {
              if (mounted && resolved is PointerScrollEvent) onPointerScroll(resolved);
            });
          }
        },
        onPointerPanZoomUpdate: onPointerPan,
        child: child,
      );

  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    if (widget.forceOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.forceOpen) _openPanel();
      });
    }
  }

  @override
  void didUpdateWidget(covariant VideoVolumeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.forceOpen == oldWidget.forceOpen) return;
    if (widget.forceOpen) {
      // After this build: the panel's overlay can't be shown in the middle of
      // one (the remote landing on the volume rebuilds the bar around it).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.forceOpen) _openPanel();
      });
    } else {
      _closePanelSoon();
    }
  }

  void _openPanel() {
    _closeTimer?.cancel();
    if (_panel.isShowing) return;
    _panel.show();
    widget.onPanelVisible?.call(true);
  }

  /// Leaving the button and arriving on the panel are separate events, and the
  /// leave lands first — reaching up to grab the slider passes through a moment
  /// where the pointer belongs to neither. Closing on a grace period rather
  /// than on the next frame lets that moment go by.
  void _closePanelSoon() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _onButton || _onPanel || sliderActive || widget.forceOpen) return;
      if (!_panel.isShowing) return;
      _panel.hide();
      widget.onPanelVisible?.call(false);
    });
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    if (_panel.isShowing) widget.onPanelVisible?.call(false);
    super.dispose();
  }

  void _setVolume(double value) {
    widget.onChanged?.call();
    ref.read(videoPlayerSettingsProvider.notifier).setVolume(value);
  }

  /// The app's one mute: the volume to come back to is remembered there, so
  /// every mute button agrees on it - this one remembered its own, and lost it
  /// whenever the bar that held it rebuilt, unmuting to 100.
  void _toggleMute() {
    widget.onChanged?.call();
    ref.read(videoPlayerSettingsProvider.notifier).toggleMute();
  }

  // On a player it is one of the player's controls and drawn as they are;
  // anywhere else (a sheet, the mini bar) the look's icon button.
  Widget _button({required String? tooltip, required IconData icon, required VoidCallback onPressed}) =>
      PlayerControlPlace.maybeOf(context) != null
      ? PlayerIconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onPressed)
      : LookIconButton(tooltip: tooltip, icon: Icon(icon), iconSize: 24, onTap: onPressed);

  Widget _muteButton(double volume) =>
      _button(tooltip: context.localized.playerVolume, icon: volumeIcon(volume), onPressed: _toggleMute);

  Widget _slider(double volume) {
    // The limit set, but 100 while casting or with a player that does not
    // amplify: both are watched so the track follows a cast starting.
    ref.watch(videoPlayerSettingsProvider.select((value) => value.maxVolume));
    ref.watch(castProvider.select((value) => value.isConnected));
    final max = ref.read(videoPlayerSettingsProvider.notifier).maxVolume;
    return FladderSlider(
        min: 0,
        max: max,
        value: volume.clamp(0.0, max),
        onChangeStart: (value) => setState(() => sliderActive = true),
        onChangeEnd: (value) {
          setState(() => sliderActive = false);
          _closePanelSoon();
        },
        onChanged: _setVolume,
      );
  }

  @override
  Widget build(BuildContext context) {
    // A cast device whose volume is fixed (a Google TV that leaves the sound
    // to the television), or surround sound that goes out as it is: there is
    // nothing for this control to turn.
    final control = ref.watch(volumeControlProvider);
    if (control == RemoteVolumeControl.fixed) return const SizedBox.shrink();
    if (control == RemoteVolumeControl.steps) return _steps();
    final volume = ref.watch(videoPlayerSettingsProvider.select((value) => value.internalVolume));
    return _scrollable(
      MouseRegion(
        onEnter: (_) {
          setState(() => mouseHovering = true);
          widget.onChanged?.call();
        },
        onExit: (_) => setState(() => mouseHovering = false),
        child: widget.collapsed ? _collapsed(() => _panelBody(volume), _muteButton(volume)) : _expanded(volume),
      ),
    );
  }

  /// A device that only takes "up" and "down": a minus and a plus, and no
  /// level, as none is known.
  Widget _steps() => _scrollable(
    widget.collapsed
        ? _collapsed(_stepsPanel, _stepsButton())
        : Row(
            mainAxisSize: widget.stretch ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: widget.stretch ? 16 : 6,
            children: [_step(up: false), Icon(volumeIcon(100), size: 20), _step(up: true)],
          ),
  );

  Widget _step({required bool up}) => _button(
    tooltip: up ? context.localized.volumeUp : context.localized.volumeDown,
    icon: up ? IconsaxPlusLinear.add : IconsaxPlusLinear.minus,
    onPressed: () => _stepVolume(up ? 1 : -1),
  );

  void _stepVolume(int by) {
    widget.onChanged?.call();
    ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(by);
  }

  /// The collapsed one, whose panel opens on hover. Pressed without a mouse,
  /// the two are in a sheet: a remote could not reach the panel's.
  Widget _stepsButton() => Semantics(
    label: context.localized.playerVolume,
    child: _button(
      // Its words would come up right over the minus.
      tooltip: null,
      icon: volumeIcon(100),
      onPressed: () {
        widget.onChanged?.call();
        if (!_panel.isShowing) showVolumeSheet(context);
      },
    ),
  );

  Widget _stepsPanel() => _panelSurface(
    Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [_step(up: true), _step(up: false)],
    ),
    const EdgeInsets.all(8),
  );

  Widget _expanded(double volume) {
    return Row(
      mainAxisSize: widget.stretch ? MainAxisSize.max : MainAxisSize.min,
      children: [
        _muteButton(volume),
        if (widget.stretch)
          Expanded(child: SizedBox(height: 30, child: _slider(volume)))
        else
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            child: SizedBox(height: 30, width: 75, child: _slider(volume)),
          ),
        SizedBox(
          width: 40,
          child: Text(
            (volume).toStringAsFixed(0),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ].addInBetween(const SizedBox(width: 6)),
    );
  }

  /// [button] alone, with [panel] unrolling above it.
  Widget _collapsed(Widget Function() panel, Widget button) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _panel,
        overlayChildBuilder: (context) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            child: MouseRegion(
              onEnter: (_) {
                _onPanel = true;
                widget.onChanged?.call();
                _openPanel();
              },
              onExit: (_) {
                _onPanel = false;
                _closePanelSoon();
              },
              // Transparent skirt down to the button's top edge, so the two
              // hover regions meet rather than leaving a seam to fall through.
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _scrollable(panel()),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          onEnter: (_) {
            _onButton = true;
            _openPanel();
          },
          onExit: (_) {
            _onButton = false;
            _closePanelSoon();
          },
          child: button,
        ),
      ),
    );
  }

  Widget _panelSurface(Widget child, EdgeInsets padding) => Material(
    color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
    borderRadius: BorderRadius.circular(24),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );

  Widget _panelBody(double volume) {
    final theme = Theme.of(context);
    return _panelSurface(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              volume.toStringAsFixed(0),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            // Turned three quarters rather than one so zero sits at the bottom
            // and the track fills upwards, the way the level reads.
            RotatedBox(
              quarterTurns: 3,
              child: SizedBox(height: 30, width: 110, child: _slider(volume)),
            ),
          ],
        ),
        // Deeper at the bottom than the top: the readout and its gap already
        // stand the track well clear of the top edge, so an even inset left
        // the zero end of the slider sitting almost on the panel's rim.
        const EdgeInsets.only(top: 12, bottom: 20, left: 9, right: 9),
    );
  }
}

IconData volumeIcon(double value) {
  if (value <= 0) {
    return IconsaxPlusLinear.volume_mute;
  }
  if (value < 50) {
    return IconsaxPlusLinear.volume_low_1;
  }
  return IconsaxPlusLinear.volume_high;
}
