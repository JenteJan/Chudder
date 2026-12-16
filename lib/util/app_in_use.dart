import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Whether the app is the one in use: its window has the focus, or the
/// pointer is moving over it - a window on a second screen is used by mouse
/// without ever being clicked into. A window behind a game is still
/// "visible" to Flutter, so only this says that nobody is looking.
///
/// What moves by itself for show - banners turning, previews playing, the
/// home page refreshing - waits while this is false. Every turn of the banner
/// decoded a backdrop and redrew its layers: a spike of CPU and GPU every few
/// seconds, felt as a dropped frame in the game in front.
final ValueNotifier<bool> appInUse = _AppInUse();

/// How long a pointer that stopped moving over an unfocused window keeps it
/// in use. A pointer left resting on a card, under a game that took the
/// focus, must not keep its preview playing.
const Duration kPointerInUse = Duration(seconds: 10);

class _AppInUse extends ValueNotifier<bool> {
  _AppInUse() : super(_focused(WidgetsBinding.instance.lifecycleState)) {
    _focusedNow = value;
    _listener = AppLifecycleListener(onStateChange: (state) {
      _focusedNow = _focused(state);
      if (_focusedNow) {
        _pointerTimer?.cancel();
        _pointerNow = false;
      }
      _update();
    });
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  // Kept for the life of the app.
  // ignore: unused_field
  late final AppLifecycleListener _listener;
  bool _focusedNow = true;
  bool _pointerNow = false;
  Timer? _pointerTimer;

  static bool _focused(AppLifecycleState? state) => state == null || state == AppLifecycleState.resumed;

  void _onPointer(PointerEvent event) {
    if (event is! PointerHoverEvent && event is! PointerMoveEvent && event is! PointerDownEvent) return;
    // Focused, the window is in use whatever the pointer does; no timer.
    if (_focusedNow) return;
    _pointerTimer?.cancel();
    _pointerTimer = Timer(kPointerInUse, () {
      _pointerNow = false;
      _update();
    });
    if (!_pointerNow) {
      _pointerNow = true;
      _update();
    }
  }

  void _update() => value = _focusedNow || _pointerNow;
}

/// Whether a film or song is playing, kept by the app's root from the
/// playback state: with one playing, what moves on screen is being watched
/// whether or not the window has the focus.
final ValueNotifier<bool> mediaPlaying = ValueNotifier(false);

/// Whether what animates for show - spinners, placeholder shimmer, scrolling
/// titles - is worth its frames: the app in use, or something playing.
final ValueListenable<bool> showAnimations = _ShowAnimations();

class _ShowAnimations extends ChangeNotifier implements ValueListenable<bool> {
  _ShowAnimations() {
    _value = _now;
    appInUse.addListener(_update);
    mediaPlaying.addListener(_update);
  }

  late bool _value;

  static bool get _now => appInUse.value || mediaPlaying.value;

  @override
  bool get value => _value;

  void _update() {
    if (_now == _value) return;
    _value = _now;
    notifyListeners();
  }
}

/// For a widget that animates for show (see [showAnimations]): hears when it
/// is worth its frames again, or no longer, through [showAnimationsChanged].
/// A spinner, a shimmer or a scrolling title behind a game drew a frame at
/// display rate for no one.
///
/// Not a [TickerMode] over the app: pictures and pages take tickers being
/// off as being out of sight, and let go of what they show.
mixin QuietWhenUnused<T extends StatefulWidget> on State<T> {
  /// Whether to animate now.
  bool get showsAnimations => showAnimations.value;

  void showAnimationsChanged(bool show);

  void _onShowAnimations() {
    if (mounted) showAnimationsChanged(showAnimations.value);
  }

  @override
  void initState() {
    super.initState();
    showAnimations.addListener(_onShowAnimations);
  }

  @override
  void dispose() {
    showAnimations.removeListener(_onShowAnimations);
    super.dispose();
  }
}
