// A play from another app is called off by its stop, at whatever point of
// starting it is.

import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/item_base_model/starting_play.dart';

void main() {
  late Completer<void> setUp;
  late CancelableOperation<void> op;
  final played = Completer<void>();

  Future<void> show() async {
    StartingPlay.waitsFor(op);
    await played.future;
  }

  Future<void> begin(StartingPlay play) async {
    setUp = Completer();
    op = CancelableOperation.fromFuture(setUp.future);
    play.begins(show);
  }

  test('while it is being set up, that is cancelled', () async {
    final play = StartingPlay();
    await begin(play);
    expect(op.isCanceled, isFalse);
    play.callOff();
    expect(op.isCanceled, isTrue);
  });

  test('called off before it is set up, it is cancelled the moment it is', () async {
    final play = StartingPlay()..callOff();
    await begin(play);
    expect(op.isCanceled, isTrue);
  });

  test('one that plays by now is left to the player, and another play is not its', () async {
    final play = StartingPlay();
    await begin(play);
    setUp.complete();
    await op.value;
    play.callOff();
    expect(op.isCanceled, isFalse);

    final own = CancelableOperation.fromFuture(Completer<void>().future);
    StartingPlay.waitsFor(own);
    play.callOff();
    expect(own.isCanceled, isFalse, reason: 'started here, by hand');
  });

  test('one that set nothing up does not take the next play for its own', () async {
    final play = StartingPlay()..begins(() async {});
    await Future<void>.delayed(Duration.zero);
    final own = CancelableOperation.fromFuture(Completer<void>().future);
    StartingPlay.waitsFor(own);
    play.callOff();
    expect(own.isCanceled, isFalse);
  });
}
