// A seek stuck with the film in hand is told from one waiting on the network
// or one that simply landed: see SeekStallJudge.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/seek_stall_judge.dart';

SeekSample _at(int second, {bool seeking = false, bool paused = false, int? position, int cached = 10}) => SeekSample(
  at: Duration(seconds: second),
  seeking: seeking,
  paused: paused,
  position: position == null ? null : Duration(seconds: position),
  cached: Duration(seconds: cached),
);

List<SeekStallVerdict> _run(Iterable<SeekSample> samples) {
  final judge = SeekStallJudge();
  return [for (final sample in samples) judge.observe(sample)];
}

void main() {
  test('a seek that lands and plays on is settled', () {
    expect(_run([_at(0, seeking: true), _at(1, position: 35), _at(2, position: 36)]), [
      SeekStallVerdict.wait,
      SeekStallVerdict.wait,
      SeekStallVerdict.settled,
    ]);
  });

  test('a seek that lands paused is settled', () {
    expect(_run([_at(0, seeking: true), _at(1, paused: true, position: 35)]).last, SeekStallVerdict.settled);
  });

  test('still seeking six seconds with the film in hand is stalled, paused or not', () {
    final verdicts = _run([for (var s = 0; s <= 6; s++) _at(s, seeking: true, paused: s > 2)]);
    expect(verdicts.sublist(0, 6), everyElement(SeekStallVerdict.wait));
    expect(verdicts.last, SeekStallVerdict.stalled);
  });

  test('still seeking with nothing read ahead is the network: it waits', () {
    expect(_run([for (var s = 0; s <= 20; s++) _at(s, seeking: true, cached: 0)]), everyElement(SeekStallVerdict.wait));
  });

  test('the clock starts when the film comes in, not at the seek', () {
    final verdicts = _run([
      for (var s = 0; s < 10; s++) _at(s, seeking: true, cached: 0),
      for (var s = 10; s <= 16; s++) _at(s, seeking: true),
    ]);
    expect(verdicts.sublist(0, 16), everyElement(SeekStallVerdict.wait));
    expect(verdicts.last, SeekStallVerdict.stalled);
  });

  test('landed, playing and standing still with the film in hand is stalled', () {
    final verdicts = _run([for (var s = 0; s <= 6; s++) _at(s, position: 35)]);
    expect(verdicts.sublist(0, 6), everyElement(SeekStallVerdict.wait));
    expect(verdicts.last, SeekStallVerdict.stalled);
  });

  test('standing still while the film is fetched is not', () {
    expect(_run([for (var s = 0; s <= 12; s++) _at(s, position: 35, cached: 1)]), everyElement(SeekStallVerdict.wait));
  });
}
