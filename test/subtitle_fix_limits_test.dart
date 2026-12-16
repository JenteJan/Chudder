// A subtitle fix that waits on Bazarr always ends: a Bazarr that stops
// answering is given up on within a few polls, one that never finishes
// within the sync's time limit, and the Bazarr fixes are only offered for a
// file Bazarr lists.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';

// A picture subtitle: the service reads nothing from the server before it
// asks Bazarr, so only Bazarr is in play.
const _path = '/media/movies/Film (2008)/Film (2008).en.sup';

/// A Bazarr that takes the sync and then answers [answers] history polls -
/// never with the sync's entry - and fails every one after.
class _Bazarr implements BazarrClient {
  _Bazarr({this.answers = 1 << 30});
  final int answers;
  int polls = 0;
  bool asked = false;

  @override
  Future<List<BazarrHistoryEntry>> history(BazarrTarget target, {Duration? timeout}) async {
    if (polls++ >= answers) throw const BazarrException(BazarrError.server, 'down');
    return const [];
  }

  @override
  Future<void> subtitleTool(BazarrTarget target, BazarrSubtitleFile file, String action,
          {Map<String, String> options = const {}}) async =>
      asked = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _plan = SubtitleFixPlan(
  file: SubtitleFileRef(itemId: 'film', index: 2, path: _path, isExternal: true),
  bazarr: BazarrMovie(radarrId: 1),
  bazarrFile: BazarrSubtitleFile(code2: 'en', path: _path),
);

/// What [future] failed with once fake time has moved on by [within], or
/// fails the test when it is still going then.
Future<Object?> _outcome(WidgetTester tester, Future<Object?> future, {required Duration within}) async {
  Object? error;
  var done = false;
  future.then<void>((_) => done = true, onError: (Object e) {
    error = e;
    done = true;
  });
  final step = const Duration(seconds: 5);
  for (var waited = Duration.zero; waited <= within && !done; waited += step) {
    await tester.pump(step);
  }
  expect(done, isTrue, reason: 'the fix was still waiting after $within');
  return error;
}

void main() {
  ProviderContainer containerFor(_Bazarr bazarr) {
    final container = ProviderContainer(overrides: [bazarrClientProvider.overrideWithValue(bazarr)]);
    addTearDown(container.dispose);
    return container;
  }

  testWidgets('a Bazarr that stops answering is given up on within a few polls', (tester) async {
    final bazarr = _Bazarr(answers: 2);
    final service = containerFor(bazarr).read(subtitleFixServiceProvider);
    final error = await _outcome(tester, service.apply(_plan, const SyncToAudioFix()), within: const Duration(minutes: 1));
    expect(bazarr.asked, isTrue);
    expect(error, isA<SubtitleFixException>().having((e) => e.message, 'message', contains('stopped answering')));
  });

  testWidgets('a sync Bazarr never finishes ends at its time limit', (tester) async {
    final bazarr = _Bazarr();
    final service = containerFor(bazarr).read(subtitleFixServiceProvider);
    final error = await _outcome(
      tester,
      service.apply(_plan, const SyncToAudioFix()),
      within: SubtitleFixLimits.sync + const Duration(seconds: 30),
    );
    expect(error, isA<SubtitleFixException>().having((e) => e.message, 'message', contains('in time')));
  });

  group('the Bazarr fixes on offer', () {
    test('none for a file Bazarr does not list', () {
      expect(bazarrTrackActions(null), isEmpty);
    });

    test('all of them for an .srt it lists', () {
      expect(bazarrTrackActions(const BazarrSubtitleFile(code2: 'en', path: '/a/Film.en.srt')), {
        SubtitleTrackAction.sync,
        SubtitleTrackAction.translate,
        SubtitleTrackAction.commonErrors,
        SubtitleTrackAction.uppercase,
      });
    });

    test('no sync for a forced file, no text clean-ups for one that is not .srt', () {
      expect(
        bazarrTrackActions(const BazarrSubtitleFile(code2: 'en', path: '/a/Film.en.forced.ass', forced: true)),
        {SubtitleTrackAction.translate},
      );
    });
  });
}
