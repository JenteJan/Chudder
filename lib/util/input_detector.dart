import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_helper.dart';
import 'package:chudder/util/on_screen_keyboard_policy.dart';

/// Decides what is in the user's hand - a pad, a pointer or a finger - from
/// what they last used, and builds the app with it.
///
/// While a pad is in use the app ignores the pointer, so a mouse left resting
/// over the page does not light up whatever the pad scrolls under it. The
/// pointer takes over again the moment it is used: moved, pressed or touched,
/// heard from the gesture binding's global route. A mouse moved there opens
/// the gate before it clicks; a press that comes with no movement first (a
/// finger, a click where the mouse already was) was hit-tested against the
/// closed gate, and is handed on to what is under it once the gate is open -
/// the first click after any arrow key used to do nothing at all.
class InputDetector extends StatefulWidget {
  final bool isDesktop;
  final bool htpcMode;

  /// Built with what is in hand, and what the last pad input came from
  /// (null until a pad has been used; see [PadKeys]).
  final Widget Function(InputDevice input, PadSource? pad) child;

  const InputDetector({super.key, required this.isDesktop, required this.htpcMode, required this.child});

  @override
  State<InputDetector> createState() => _InputDetectorState();
}

class _InputDetectorState extends State<InputDetector> {
  late InputDevice _currentInput = widget.htpcMode
      ? InputDevice.dPad
      : (widget.isDesktop || kIsWeb)
      ? InputDevice.pointer
      : InputDevice.touch;

  /// A media centre starts on its pad; which kind is not known yet, and its
  /// television layout does not ask.
  late PadSource? _pad = widget.htpcMode ? PadSource.keyboard : null;

  /// The gate that keeps the pointer out while a pad is in use.
  final GlobalKey _gateKey = GlobalKey(debugLabel: 'padPointerGate');

  static final _arrowKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  @override
  void initState() {
    super.initState();
    ServicesBinding.instance.keyboard.addHandler(_handleKeyPress);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointerEvent);
  }

  @override
  void dispose() {
    ServicesBinding.instance.keyboard.removeHandler(_handleKeyPress);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_handlePointerEvent);
    super.dispose();
  }

  bool _handleKeyPress(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final arrow = _arrowKeys.contains(event.logicalKey);
    // The caret's own keys in a text field, whatever sent them.
    if (arrow && isEditableTextFocused()) return false;
    // A controller's button or a remote's OK: a pad, and one that cannot
    // type. Only a key no controller has turns it back into a keyboard; the
    // arrows are on both and leave it as it was.
    if (PadKeys.fromController(event)) {
      _updatePad(PadSource.controller);
      _updateInputDevice(InputDevice.dPad);
      return false;
    }
    if (_pad != null && PadKeys.fromKeyboard(event)) _updatePad(PadSource.keyboard);
    if (arrow) {
      _updatePad(_pad ?? PadSource.keyboard);
      _updateInputDevice(InputDevice.dPad);
    }
    return false;
  }

  void _updatePad(PadSource pad) {
    if (_pad == pad) return;
    setState(() => _pad = pad);
  }

  /// Every pointer event, as it is routed.
  void _handlePointerEvent(PointerEvent event) {
    final device = switch (event.kind) {
      PointerDeviceKind.touch || PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => InputDevice.touch,
      PointerDeviceKind.mouse || PointerDeviceKind.trackpad => InputDevice.pointer,
      PointerDeviceKind.unknown => null,
    };
    if (device == null) return;
    final used = switch (event) {
      PointerDownEvent() || PointerPanZoomStartEvent() || PointerScrollEvent() => true,
      // The mouse really moving. Content scrolling under a resting cursor
      // sends no events at all.
      PointerHoverEvent(:final delta) || PointerMoveEvent(:final delta) => delta != Offset.zero,
      _ => false,
    };
    if (!used) return;
    final gated = _currentInput == InputDevice.dPad;
    // Only a press lets go of the selection: a mouse nudged while the
    // keyboard holds a control leaves it there, and the keys still reach it.
    _updateInputDevice(device, unfocus: event is PointerDownEvent);
    if (gated && event is PointerDownEvent) _handOnPress(event);
  }

  /// Delivers [event], a press the closed gate kept from everything under it,
  /// to what is under it now that the gate is open.
  ///
  /// Called from the global route, which runs as the binding handles the
  /// press - just before it closes the press's gesture arena. The recognizers
  /// under the pointer join that arena here and follow the pointer from now
  /// on through its own route, so the release completes the tap as usual.
  /// Whatever stands outside the gate had this press already and is skipped.
  void _handOnPress(PointerDownEvent event) {
    final gate = _gateKey.currentContext?.findRenderObject();
    if (gate == null) return;
    final result = HitTestResult();
    GestureBinding.instance.hitTestInView(result, event.position, event.viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is! RenderObject || !_isBelow(target, gate)) continue;
      target.handleEvent(event.transformed(entry.transform), entry);
    }
  }

  static bool _isBelow(RenderObject node, RenderObject ancestor) {
    for (RenderObject? at = node.parent; at != null; at = at.parent) {
      if (identical(at, ancestor)) return true;
    }
    return false;
  }

  void _updateInputDevice(InputDevice device, {bool unfocus = true}) {
    if (_currentInput == device) return;
    if (device != InputDevice.dPad) {
      // Opened now, not when the rebuild gets to it: the press is handed on
      // through it straight away, and the click after a hover can come
      // before the next frame.
      final gate = _gateKey.currentContext?.findRenderObject();
      if (gate is RenderIgnorePointer) gate.ignoring = false;
      if (unfocus) FocusManager.instance.primaryFocus?.unfocus();
    }
    setState(() {
      _currentInput = device;
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      key: _gateKey,
      ignoring: _currentInput == InputDevice.dPad,
      child: Builder(builder: (context) => widget.child(_currentInput, _pad)),
    );
  }
}
