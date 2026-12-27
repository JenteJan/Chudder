import 'dart:async';

import 'package:async/async.dart';

import 'package:chudder/util/item_base_model/loading_cards.dart';

/// A play another app asked for, until it is with the player. Before that
/// nothing plays yet to be stopped, and it can only be called off.
class StartingPlay {
  CancelableOperation? _op;

  bool get calledOff => _calledOff;
  bool _calledOff = false;

  void callOff() {
    _calledOff = true;
    final op = _op;
    if (op == null || op.isCompleted || op.isCanceled) return;
    op.cancel();
    LoadingCards.closeAll();
  }

  static StartingPlay? _next;

  /// The play set up next is this one, until [play] is done: one that only
  /// brought back what played already waits for nothing.
  void begins(Future<void> Function() play) {
    _next = this;
    unawaited(play().whenComplete(() {
      if (identical(_next, this)) _next = null;
    }));
  }

  /// What is shown as loading waits for [op].
  static void waitsFor(CancelableOperation op) {
    final play = _next;
    _next = null;
    if (play == null) return;
    play._op = op;
    if (play._calledOff) play.callOff();
  }
}
