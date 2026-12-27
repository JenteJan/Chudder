import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import 'package:auto_route/auto_route.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_helper.dart';
import 'package:chudder/util/web_navigation_guard/web_navigation_guard.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';
import 'package:chudder/widgets/shared/back_clears_search.dart';

/// Every key that means back: a keyboard's Backspace and Escape, a remote's
/// back, a browser key's and a gamepad's B. Only Backspace counted, so a
/// keyboard's Escape and a gamepad did nothing on a page.
final Set<LogicalKeyboardKey> backKeys = {
  LogicalKeyboardKey.backspace,
  LogicalKeyboardKey.escape,
  LogicalKeyboardKey.goBack,
  LogicalKeyboardKey.browserBack,
  LogicalKeyboardKey.gameButtonB,
};

bool isBackKey(LogicalKeyboardKey key) => backKeys.contains(key);

/// The back keys the platform turns into a back of its own, which reaches the
/// app through the router and its pop scopes like a back gesture.
///
/// Android's back and a gamepad's B (which Android answers with back when the
/// app does not take the key) end in the system's back, and from there in
/// auto_route, every page's PopScope and the closing of the app at the root
/// (see util/android_back.dart). Taken here as a key, the root's back would
/// have been swallowed and the app never closed. A browser goes back through
/// its own history for its back key, which the app follows.
bool _platformAnswersBack(LogicalKeyboardKey key) {
  if (kIsWeb) return key == LogicalKeyboardKey.browserBack;
  if (defaultTargetPlatform == TargetPlatform.android) {
    return key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.gameButtonB;
  }
  return false;
}

class BackIntentDpad extends StatelessWidget {
  final Widget child;

  /// How to go back. Defaults to popping whatever router this sits in; the
  /// app-wide instance passes the root router, because it is mounted above
  /// any router scope and has none in its context.
  final VoidCallback? onBack;

  /// Going forward, where there is a history to go forward through. Only the
  /// app-wide instance supplies this: a router cannot redo a pop on its own,
  /// so the routes that were left have to be remembered separately.
  final VoidCallback? onForward;

  const BackIntentDpad({required this.child, this.onBack, this.onForward, super.key});

  /// The pointer whose back-click has already been answered.
  ///
  /// These nest - the player's sits inside the app-wide one - and a single
  /// click reaches every listener on the way out, which would pop once per
  /// listener. Flutter dispatches innermost first, so the deepest one claims
  /// the pointer and the rest stand down.
  static int? _handledPointer;

  @override
  Widget build(BuildContext context) {
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch) {
      return child;
    }
    return Listener(
      onPointerDown: (event) {
        // In a browser the side buttons are the browser's own back and
        // forward, which the app follows from the step itself (main.dart).
        // Answering the press here as well went back twice: once on the
        // press, and again on the release when the browser took its step.
        if (kIsWeb) return;
        final isBack = (event.buttons & kBackMouseButton) != 0;
        final isForward = (event.buttons & kForwardMouseButton) != 0;
        if (!isBack && !isForward) return;
        if (isEditableTextFocused()) {
          // A click while typing leaves the page and what was typed alone,
          // but for a search: back empties that first, as it does by any
          // other way, and leaves from an empty one.
          if (!isBack || !BackClearsSearch.isFocused) return;
          if (_handledPointer == event.pointer) return;
          if (closeTopAnchoredPopover() || BackClearsSearch.clearFocused()) {
            _handledPointer = event.pointer;
            return;
          }
        }

        // Claim the pointer only when this instance will actually act on it.
        // The nested instances handle back but not forward, and claiming a
        // forward click just to drop it swallowed the press before the
        // app-wide handler - the only one that knows the history - could see
        // it.
        if (isForward) {
          final forward = onForward;
          if (forward == null) return;
          if (_handledPointer == event.pointer) return;
          _handledPointer = event.pointer;
          forward();
          return;
        }

        if (_handledPointer == event.pointer) return;
        _handledPointer = event.pointer;
        _goBack(context);
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent) {
            return KeyEventResult.ignored;
          }

          final key = event.logicalKey;
          if (!isBackKey(key) || _platformAnswersBack(key)) {
            return KeyEventResult.ignored;
          }

          final inField = isEditableTextFocused();
          // In a field Backspace deletes.
          if (inField && key == LogicalKeyboardKey.backspace) return KeyEventResult.ignored;

          // A panel hanging under a chip goes before the page does.
          if (closeTopAnchoredPopover()) return KeyEventResult.handled;

          if (inField) {
            // Any other back leaves the field before the page: a search
            // with something in it is emptied first, as back does to it
            // anywhere, and any other field is stepped out of, so a slip of
            // Escape does not throw away what was typed with the page.
            if (!BackClearsSearch.clearFocused()) leaveEditableText(context);
            return KeyEventResult.handled;
          }

          _goBack(context);
          return KeyEventResult.handled;
        },
        child: child,
      ),
    );
  }

  void _goBack(BuildContext context) {
    // Through the browser's history, like every other back in a browser, so
    // its entries keep matching the pages and its forward stays usable.
    if (kIsWeb) {
      webHistoryBack();
      return;
    }
    final back = onBack;
    if (back != null) {
      back();
      return;
    }
    context.maybePop();
  }
}

class BackIntent extends Intent {
  const BackIntent();
}
