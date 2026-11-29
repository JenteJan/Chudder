import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether a remote or a keyboard is steering the selection, so a control
/// that holds it should show it.
///
/// Flutter's highlight mode turns traditional on any key, and a phone sends
/// keys of its own: its volume buttons, a headset's play button. Taken for a
/// remote, those lit whatever button last had the selection - the ⋯ a sheet
/// had been opened from stayed marked after the sheet closed. A mode that one
/// of those turned on does not count until a key that steers is pressed.
abstract final class KeySteering {
  /// Whether controls should mark the selection now.
  static ValueListenable<bool> get listenable {
    _ensure();
    return _active;
  }

  static bool get active => listenable.value;

  static final ValueNotifier<bool> _active = ValueNotifier(_compute());

  /// Set when the highlight mode turned traditional on a phone's own key.
  static bool _byDeviceKey = false;

  /// The focus manager listened to: tests replace it between tests.
  static FocusManager? _on;

  static final Set<LogicalKeyboardKey> _deviceKeys = {
    LogicalKeyboardKey.audioVolumeUp,
    LogicalKeyboardKey.audioVolumeDown,
    LogicalKeyboardKey.audioVolumeMute,
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaStop,
    LogicalKeyboardKey.mediaTrackNext,
    LogicalKeyboardKey.mediaTrackPrevious,
    LogicalKeyboardKey.mediaFastForward,
    LogicalKeyboardKey.mediaRewind,
    LogicalKeyboardKey.headsetHook,
    LogicalKeyboardKey.power,
    LogicalKeyboardKey.camera,
  };

  static bool _compute() => FocusManager.instance.highlightMode == FocusHighlightMode.traditional && !_byDeviceKey;

  static void _ensure() {
    final manager = FocusManager.instance;
    if (identical(_on, manager)) return;
    _on = manager;
    _byDeviceKey = false;
    manager.addHighlightModeListener(_onMode);
    manager.addEarlyKeyEventHandler(_onKey);
    _active.value = _compute();
  }

  // The keyboard has taken the key in by the time the mode changes, so the
  // keys held down are the ones that changed it.
  static void _onMode(FocusHighlightMode mode) {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    _byDeviceKey =
        mode == FocusHighlightMode.traditional && pressed.isNotEmpty && pressed.every(_deviceKeys.contains);
    _active.value = _compute();
  }

  static KeyEventResult _onKey(KeyEvent event) {
    if (_byDeviceKey && event is KeyDownEvent && !_deviceKeys.contains(event.logicalKey)) {
      _byDeviceKey = false;
      _active.value = _compute();
    }
    return KeyEventResult.ignored;
  }
}
