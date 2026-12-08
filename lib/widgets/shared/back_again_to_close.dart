import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/back_intent_dpad.dart';

/// The back that would close the app, asked for twice.
///
/// On a television a back that came late - the remote's press landing after
/// the page it was meant for had already gone - closed the app from the home
/// screen without a word. The first back there now only says that another one
/// closes; a second within [window] does. Any other key, or the page or tab
/// changing ([cancel]), takes the offer back, so a back pressed long after is
/// a first one again.
///
/// The notice is a [FladderSnack.countdown]: large at the bottom, with a back
/// arrow and a bar that empties as the offer runs out - two seconds and the
/// small line at the top were gone before they were read from the sofa.
/// Nothing in it can be selected, so the remote's selection stays where it
/// was.
class BackAgainToClose {
  BackAgainToClose({this.window = defaultWindow});

  /// Long enough to read the notice from across the room and still answer it.
  static const defaultWindow = Duration(seconds: 4);

  /// How long the second back has to come.
  final Duration window;

  /// One notice at a time, however many backs ask for it.
  static const _noticeTag = #backAgainToClose;

  Timer? _timer;
  FladderSnackHandle? _notice;

  /// Whether a back now would close the app.
  bool get armed => _timer != null;

  /// Whether this back may close the app: the second within [window]. The
  /// first puts up the notice in [context]'s overlay and waits for it.
  bool confirm(BuildContext context) {
    if (armed) {
      cancel();
      return true;
    }
    _timer = Timer(window, cancel);
    HardwareKeyboard.instance.addHandler(_onKey);
    _notice = FladderSnack.countdown(
      context.localized.pressBackAgainToClose,
      // The arrow the app's back buttons draw.
      icon: Icons.arrow_back,
      context: context,
      duration: window,
      tag: _noticeTag,
    );
    return false;
  }

  /// Listens only: the key goes on to do what it does.
  bool _onKey(KeyEvent event) {
    // A remote's back reaches the keyboard before it reaches the app as a
    // back, so the second back must not take the offer back itself.
    if (event is KeyDownEvent && !isBackKey(event.logicalKey)) cancel();
    return false;
  }

  /// Takes the offer back, with its notice: the next back is a first one.
  void cancel() {
    final timer = _timer;
    if (timer == null) return;
    timer.cancel();
    _timer = null;
    HardwareKeyboard.instance.removeHandler(_onKey);
    _notice?.close();
    _notice = null;
  }
}
