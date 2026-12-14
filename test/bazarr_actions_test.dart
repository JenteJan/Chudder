// Every subtitle action Bazarr does, end to end against a fake Bazarr that
// speaks its HTTP API and a fake Jellyfin over the same files: the action is
// asked of Bazarr with the right parameters, the app waits for it, and the
// changed or new subtitle is what the server lists and serves after. Then the
// ways it goes wrong under ordinary circumstances: Bazarr doesn't know the
// file, it is slow but within the limit, past the limit, it answers with an
// error, and the server's refresh fails.
//
// Everything runs on fake time, with SubtitleFixLimits' own values.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';

import 'helpers/fake_subtitle_servers.dart';

/// One Bazarr action, as the tests drive it.
class _Action {
  const _Action(
    this.name,
    this.fix, {
    required this.tools,
    required this.fileChanged,
    this.suffix = 'en.srt',
    this.newSuffix,
    this.bazarrOnly = true,
    this.uploads = true,
    required this.slow,
    required this.tooSlow,
    required this.tooSlowError,
    required this.limit,
  });

  final String name;
  final SubtitleFix fix;

  /// The `action` of every PATCH subtitles Bazarr gets, in order.
  final List<String> tools;

  /// The subtitle file it acts on, after the video's name.
  final String suffix;

  /// The file the result is in when it is a new one.
  final String? newSuffix;

  /// What the result says, once it is in.
  final bool Function(String text) fileChanged;

  /// Offered only with Bazarr; the others are the app's too.
  final bool bazarrOnly;

  /// The account may hand the server files (an admin). The timing fixes go
  /// through Bazarr only for one that may not.
  final bool uploads;

  /// Bazarr slow, but within the action's limit; and past it.
  final void Function(FakeSubtitleServers servers) slow;
  final void Function(FakeSubtitleServers servers) tooSlow;
  final String tooSlowError;

  /// How long the action may take at most before it is given up, give or
  /// take a poll.
  final Duration limit;
}

const _requestLimit = Duration(seconds: 20); // BazarrClient.requestTimeout

/// Bazarr takes most of a request's time to answer the tool - still inside
/// its limit.
void _slowAnswers(FakeSubtitleServers servers) => servers.latencyFor['PATCH subtitles'] = const Duration(seconds: 15);

void _hangsOnTool(FakeSubtitleServers servers) => servers.failures['PATCH subtitles'] = const FakeFailure.hang();

final _actions = [
  _Action(
    'sync to the audio',
    const SyncToAudioFix(),
    tools: ['sync'],
    fileChanged: (text) => firstCueStart(text) == const Duration(milliseconds: 2500),
    slow: (s) => s.jobTime = SubtitleFixLimits.sync - const Duration(minutes: 1),
    tooSlow: (s) => s.jobTime = SubtitleFixLimits.sync + const Duration(minutes: 1),
    tooSlowError: "didn't finish syncing",
    limit: SubtitleFixLimits.sync,
  ),
  _Action(
    'translate',
    const TranslateFix('nl'),
    tools: ['translate'],
    newSuffix: 'nl.srt',
    fileChanged: (text) => text.contains('[nl] WHO IS THERE?'),
    slow: (s) => s.jobTime = SubtitleFixLimits.translate - const Duration(seconds: 30),
    tooSlow: (s) => s.jobTime = SubtitleFixLimits.translate + const Duration(minutes: 1),
    tooSlowError: "couldn't translate",
    limit: SubtitleFixLimits.translate,
  ),
  _Action(
    'fix common errors',
    const CommonErrorsFix(),
    tools: ['OCR_fixes', 'common'],
    fileChanged: (text) => text.contains('I think so, friend.'),
    slow: _slowAnswers,
    tooSlow: _hangsOnTool,
    tooSlowError: "didn't answer in time",
    limit: _requestLimit,
  ),
  _Action(
    'fix ALL CAPS',
    const UppercaseFix(),
    tools: ['fix_uppercase'],
    fileChanged: (text) => text.contains('\nWho is there?\n'),
    slow: _slowAnswers,
    tooSlow: _hangsOnTool,
    tooSlowError: "didn't answer in time",
    limit: _requestLimit,
  ),
  _Action(
    'remove hearing-impaired text',
    const RemoveHearingImpairedFix(),
    tools: ['remove_HI'],
    suffix: 'en.hi.srt',
    newSuffix: 'en.srt',
    bazarrOnly: false,
    fileChanged: (text) => !text.contains('[DOOR SLAMS]') && text.contains('WHO IS THERE?'),
    // The new file shows within the 10 s the app looks for it.
    slow: (s) => s.jobTime = const Duration(seconds: 8),
    tooSlow: _hangsOnTool,
    tooSlowError: "didn't answer in time",
    limit: _requestLimit,
  ),
  _Action(
    'shift the timing (an account that may not upload)',
    const ShiftFix(Duration(milliseconds: -750)),
    tools: ['shift_offset(h=0,m=0,s=0,ms=-750)'],
    bazarrOnly: false,
    uploads: false,
    fileChanged: (text) => firstCueStart(text) == const Duration(milliseconds: 250),
    slow: _slowAnswers,
    tooSlow: _hangsOnTool,
    tooSlowError: "didn't answer in time",
    limit: _requestLimit,
  ),
  _Action(
    'fix the frame rate (an account that may not upload)',
    const FrameRateFix(25, 23.976),
    tools: ['change_FPS(from=25,to=23.976)'],
    bazarrOnly: false,
    uploads: false,
    fileChanged: (text) => firstCueStart(text) == const Duration(milliseconds: 1043),
    slow: _slowAnswers,
    tooSlow: _hangsOnTool,
    tooSlowError: "didn't answer in time",
    limit: _requestLimit,
  ),
];

typedef _Setup = ({FakeSubtitleServers servers, FakeVideo film, String path});

/// A film with one subtitle file, known to Bazarr unless said otherwise.
_Setup _film({String suffix = 'en.srt', bool bazarrKnows = true}) {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/media/movies/The Film (2008)',
    baseName: 'The Film (2008)',
    bazarrId: 7,
  );
  final servers = FakeSubtitleServers([film]);
  final path = servers.addSubtitle(film, suffix, sampleSrt, bazarrKnows: bazarrKnows);
  return (servers: servers, film: film, path: path);
}

class _Outcome {
  _Outcome(this.plan, this.result, this.error, this.took);
  final SubtitleFixPlan? plan;
  final SubtitleFixResult? result;
  final Object? error;

  /// Fake time from the plan to the end.
  final Duration took;

  String get message => error is SubtitleFixException ? (error as SubtitleFixException).message : '$error';
}

/// Plans [fix] for the file at [path] and makes it, as the player does, on
/// fake time; fails the test if it is still going after [within]. Without
/// [fix], only plans.
_Outcome _run(
  FakeSubtitleServers servers,
  FakeVideo video,
  String path,
  SubtitleFix? fix, {
  bool admin = true,
  Duration within = const Duration(minutes: 15),
}) {
  return fakeAsync((time) {
    final container = ProviderContainer(
      overrides: servers.overrides(admin: admin, manageSubtitles: admin),
    );
    final service = container.read(subtitleFixServiceProvider);
    SubtitleFixPlan? plan;
    SubtitleFixResult? result;
    Object? error;
    var done = false;
    final start = time.elapsed;
    servers
        .run(() async {
          plan = await service.plan(servers.fileRef(video, path));
          return fix == null ? null : service.apply(plan!, fix);
        })
        .then<void>((value) => result = value, onError: (Object e) => error = e)
        .whenComplete(() => done = true);
    while (!done && time.elapsed - start < within) {
      time.elapse(const Duration(milliseconds: 250));
    }
    final took = time.elapsed - start;
    container.dispose();
    expect(done, isTrue, reason: '$fix was still going after $within');
    return _Outcome(plan, result, error, took);
  });
}

void main() {
  for (final action in _actions) {
    group(action.name, () {
      _Outcome run(_Setup setup, {bool apply = true}) =>
          _run(setup.servers, setup.film, setup.path, apply ? action.fix : null, admin: action.uploads);

      String expectedPath(String path) =>
          action.newSuffix == null ? path : path.replaceFirst(action.suffix, action.newSuffix!);

      test('normal: Bazarr is asked, the fixed file is what the server lists and serves', () {
        final setup = _film(suffix: action.suffix);
        final outcome = run(setup);
        expect(outcome.error, isNull);
        expect(outcome.plan!.throughBazarr(action.fix), isTrue);

        final tools = setup.servers.toolCalls;
        expect(tools.map((c) => c.action), action.tools);
        for (final call in tools) {
          expect(call.fields, {
            'language': action.fix is TranslateFix ? 'nl' : 'en',
            'type': 'movie',
            'id': '7',
            'path': setup.path,
            'forced': 'False',
            'hi': action.suffix.contains('.hi.') ? 'True' : 'False',
          });
        }

        final result = outcome.result!;
        expect(result.path, expectedPath(setup.path));
        expect(result.inPlace, action.newSuffix == null);
        expect(result.stream?.path, expectedPath(setup.path), reason: 'the server lists the result');
        expect(action.fileChanged(setup.servers.disk[result.path]!), isTrue, reason: setup.servers.disk[result.path]);
      });

      test('Bazarr does not know the file: ${action.bazarrOnly ? 'not offered' : 'not asked'}', () {
        final setup = _film(suffix: action.suffix, bazarrKnows: false);
        final plan = run(setup, apply: false).plan!;
        expect(plan.bazarrFile, isNull);
        if (action.bazarrOnly) {
          expect(plan.supports(action.fix), isFalse);
          expect(run(setup).message, contains('not available'));
        } else {
          // The app makes it itself then: Bazarr is never handed a file it
          // does not list.
          expect(plan.throughBazarr(action.fix), isFalse);
        }
        expect(setup.servers.toolCalls, isEmpty);
      });

      test('Bazarr slow, but within the limit: it still lands', () {
        final setup = _film(suffix: action.suffix);
        action.slow(setup.servers);
        final outcome = run(setup);
        expect(outcome.error, isNull);
        expect(action.fileChanged(setup.servers.disk[expectedPath(setup.path)]!), isTrue);
        expect(outcome.result!.stream?.path, expectedPath(setup.path));
        final answer = setup.servers.latencyFor['PATCH subtitles'] ?? Duration.zero;
        final waited = setup.servers.jobTime > answer ? setup.servers.jobTime : answer;
        expect(outcome.took, greaterThanOrEqualTo(waited), reason: 'the app waited for Bazarr');
      });

      test('Bazarr past the limit: given up, with a message saying so', () {
        final setup = _film(suffix: action.suffix);
        action.tooSlow(setup.servers);
        final outcome = run(setup);
        expect(outcome.error, isA<SubtitleFixException>());
        expect(outcome.message, contains(action.tooSlowError));
        // Given up at the limit, give or take the reads around it.
        expect(outcome.took, greaterThanOrEqualTo(action.limit));
        expect(outcome.took, lessThan(action.limit + const Duration(minutes: 1)));
      });

      test('Bazarr answers with an error: its message, and the file untouched', () {
        final setup = _film(suffix: action.suffix);
        setup.servers.failures['PATCH subtitles'] = const FakeFailure.status(500, 'The tool failed on this file');
        final outcome = run(setup);
        expect(outcome.message, 'The tool failed on this file');
        expect(setup.servers.disk, {setup.path: sampleSrt}, reason: 'nothing changed, nothing new');
      });

      test('the server refresh fails: the fixed file is still picked up', () {
        final setup = _film(suffix: action.suffix);
        setup.servers
          ..refreshFails = true
          // A new file is then listed only once Jellyfin notices it itself.
          ..listsWithoutRefresh = true;
        final outcome = run(setup);
        expect(outcome.error, isNull);
        expect(setup.servers.refreshes, action.uploads ? 1 : 0, reason: 'only an admin asks for one');
        expect(outcome.result!.stream?.path, expectedPath(setup.path));
        expect(action.fileChanged(setup.servers.disk[outcome.result!.path]!), isTrue);
      });
    });
  }

  test('an episode goes to Bazarr by its episode id', () {
    final episode = FakeVideo.episode(
      itemId: 'episode',
      seriesItemId: 'show',
      title: 'The Show',
      folder: '/media/shows/The Show/Season 01',
      baseName: 'The Show - S01E02',
      season: 1,
      episode: 2,
      bazarrId: 512,
    );
    final servers = FakeSubtitleServers([episode]);
    final path = servers.addSubtitle(episode, 'en.srt', sampleSrt);
    final outcome = _run(servers, episode, path, const SyncToAudioFix());
    expect(outcome.error, isNull);
    expect(servers.toolCalls.single.fields, containsPair('type', 'episode'));
    expect(servers.toolCalls.single.fields, containsPair('id', '512'));
    expect(firstCueStart(servers.disk[path]!), const Duration(milliseconds: 2500));
  });

  test('a sync whose history entry shows a few reads late is still seen', () {
    final setup = _film();
    setup.servers.historyAfterReads = 3;
    final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
    expect(outcome.error, isNull);
    expect(outcome.result!.inPlace, isTrue);
  });

  test('a sync Bazarr says it took and never does is given up at the limit', () {
    final setup = _film();
    setup.servers.jobsDoNothing = true;
    final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
    expect(outcome.message, contains("didn't finish syncing"));
    expect(outcome.took, lessThan(SubtitleFixLimits.sync + const Duration(minutes: 1)));
  });

  test('a sync Bazarr reports done without changing the file: said so', () {
    final setup = _film();
    setup.servers.jobsChangeNothing = true;
    final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
    expect(outcome.message, contains("didn't change the subtitle file"));
    expect(outcome.took, lessThan(const Duration(minutes: 1)));
  });

  test('nothing in capitals to fix: done after a short look, the file as it was', () {
    final setup = _film();
    final tidy = sampleSrt.replaceFirst('[DOOR SLAMS]', '[door slams]').replaceFirst('WHO IS THERE?', 'Who is there?');
    setup.servers.disk[setup.path] = tidy;
    final outcome = _run(setup.servers, setup.film, setup.path, const UppercaseFix());
    expect(outcome.error, isNull);
    expect(setup.servers.disk[setup.path], tidy);
    expect(outcome.took, lessThan(const Duration(seconds: 15)));
  });

  test('a translation with no translator set up in Bazarr says where to set one up', () {
    final setup = _film();
    setup.servers.translatorSetUp = false;
    final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
    expect(outcome.message, contains('Settings > Subtitles > Translating'));
  });

  test('a translation the server never lists: the new path, but no stream to play', () {
    final setup = _film();
    setup.servers.refreshFails = true;
    final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
    expect(outcome.error, isNull);
    expect(outcome.result!.path, endsWith('.nl.srt'));
    expect(outcome.result!.stream, isNull);
  });

  test('no Bazarr text clean-ups for a file that is not .srt', () {
    final setup = _film(suffix: 'en.ass');
    final plan = _run(setup.servers, setup.film, setup.path, null).plan!;
    expect(plan.bazarrFile, isNotNull);
    expect(plan.supports(const CommonErrorsFix()), isFalse);
    expect(plan.supports(const UppercaseFix()), isFalse);
    expect(plan.supports(const SyncToAudioFix()), isTrue);
    expect(plan.supports(const TranslateFix('nl')), isTrue);
  });

  test('Bazarr down while the item is looked up: nothing of it is offered', () {
    final setup = _film();
    setup.servers.failures['GET system/searches'] = const FakeFailure.status(503);
    final plan = _run(setup.servers, setup.film, setup.path, null).plan!;
    expect(plan.bazarr, isNull);
    expect(plan.supports(const SyncToAudioFix()), isFalse);
  });

  test('a wrong API key: nothing of Bazarr is offered', () {
    final setup = _film();
    setup.servers.apiKey = 'another';
    final plan = _run(setup.servers, setup.film, setup.path, null).plan!;
    expect(plan.bazarr, isNull);
    expect(setup.servers.bazarrCalls, isNotEmpty);
  });
}
