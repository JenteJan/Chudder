import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/widgets/syncplay/syncplay_extensions.dart';
import 'package:chudder/widgets/syncplay/syncplay_spinner.dart';

/// While the player's controls are hidden, the SyncPlay button's word - what
/// is on its way, "Pausing", "Catching up", "Switching" - floating at the top
/// of the picture with its thin spinner, so it is clear why playback is
/// behaving oddly.
///
/// Deliberately NOT a centered card: drift corrections and quick commands
/// fire often during normal group playback, and a mid-screen card on every
/// one made the video unwatchable. It also only appears when the syncing
/// state has persisted for a moment — sub-second blips (a routine
/// pause/unpause, a single rate nudge) resolve before it ever shows.
class SyncPlayCommandIndicator extends ConsumerStatefulWidget {
  const SyncPlayCommandIndicator({super.key});

  @override
  ConsumerState<SyncPlayCommandIndicator> createState() => _SyncPlayCommandIndicatorState();
}

class _SyncPlayCommandIndicatorState extends ConsumerState<SyncPlayCommandIndicator> {
  /// How long the syncing state must persist before the word appears.
  static const _showDelay = Duration(milliseconds: 600);

  Timer? _showTimer;
  String _lastWord = '';
  bool _shown = false;

  /// Whether the word is in the tree at all. It carries an indeterminate
  /// spinner, which keeps ticking (and rebuilding the player at 60 fps) while
  /// hidden behind an opacity of zero, so it is only mounted while visible or
  /// fading out.
  bool _inTree = false;

  @override
  void dispose() {
    _showTimer?.cancel();
    super.dispose();
  }

  /// What the last build wanted, for the deferred flips to check against.
  bool _wanted = false;

  /// Shown, and now on its way out: left to the fade to unmount.
  bool _fadingOut = false;

  /// Called from build, so state flips are deferred (a timer for showing, a
  /// post-frame callback for the rest) — setState during build is illegal.
  void _syncVisibility(bool wanted) {
    _wanted = wanted;
    if (wanted) {
      if (_shown || _showTimer != null) return;
      if (_inTree) {
        // Mounted and not yet shown: either the frame after the wait (the
        // fade-in is a frame away) or it came back while fading out, when it
        // has already been waited for. Either way, in. Without this the build
        // that mounted it started a second wait, and every wait after that
        // another, so it never came up at all.
        _flipAfterFrame();
        return;
      }
      _showTimer = Timer(_showDelay, () {
        _showTimer = null;
        if (!mounted || !_wanted) return;
        // Mount first at opacity zero, then flip shown on the next frame so
        // the word still fades in rather than popping.
        setState(() => _inTree = true);
      });
    } else {
      _showTimer?.cancel();
      _showTimer = null;
      // Fade out what is shown; unmount at once what never got to show.
      if (_shown || _inTree) _flipAfterFrame();
    }
  }

  void _flipAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_wanted && _inTree && !_shown) {
        setState(() {
          _shown = true;
          _fadingOut = false;
        });
      } else if (!_wanted && _shown) {
        setState(() {
          _shown = false;
          _fadingOut = true;
        });
      } else if (!_wanted && _inTree && !_shown && !_fadingOut) {
        setState(() => _inTree = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = SyncPlayStatus.watch(ref);
    // With the controls up the SyncPlay button in the top bar says the same
    // word, and this would only sit on top of the bar.
    final controlsUp = ref.watch(playerControlsVisibleProvider);
    _syncVisibility(status.busy && !controlsUp);

    if (!_inTree) return const SizedBox.shrink();

    // Held while fading out, when the status has already gone quiet.
    final word = status.word(context);
    if (word != null) _lastWord = word;
    const shadow = [Shadow(color: Color(0xE6000000), offset: Offset(0, 1), blurRadius: 4)];

    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: MediaQuery.orientationOf(context) == Orientation.portrait ? 12 : 24),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 250),
              opacity: _shown ? 1 : 0,
              onEnd: () {
                if (mounted && !_shown) {
                  setState(() {
                    _inTree = false;
                    _fadingOut = false;
                  });
                }
              },
              // No box: the word floats on the picture, held off it by its
              // shadow, like subtitles.
              child: SizedBox(
                height: 34,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      const SyncPlaySpinner(size: 15),
                      Text(
                        _lastWord,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          shadows: shadow,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
