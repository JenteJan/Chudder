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
    tooSlowError: 'still syncing',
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
    // Its job never moves: the translator isn't answering.
    tooSlowError: "translator isn't answering",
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
  Duration within = const Duration(minutes: 30),
  void Function(ProviderContainer container)? listen,
}) {
  return fakeAsync((time) {
    final container = ProviderContainer(
      overrides: servers.overrides(admin: admin, manageSubtitles: admin),
    );
    listen?.call(container);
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

  test('a sync Bazarr reports done without changing the file: already in sync', () {
    final setup = _film();
    setup.servers.jobsChangeNothing = true;
    final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
    expect(outcome.error, isNull);
    expect(outcome.result!.unchanged, isTrue);
    expect(outcome.result!.inSync, isTrue);
    expect(outcome.took, lessThan(const Duration(minutes: 1)));
  });

  // Twelve Monkeys, 2026-12-16: Bazarr's sync job counted to 100% and ended
  // "completed" in 39 s, renamed "Sync failed <file>", saying it rejected
  // the result; no history entry, the file untouched. The app waited for
  // the history entry for six minutes and then said it took too long.
  group('a sync job that ends', () {
    const job = Duration(seconds: 40);
    // The job's end, a few polls and Bazarr's settle time: well short of
    // the six minutes a sync may take.
    final promptly = job + SubtitleFixLimits.settle + const Duration(seconds: 15);

    _Setup syncing(void Function(FakeSubtitleServers servers) script) {
      final setup = _film();
      setup.servers.jobTime = job;
      script(setup.servers);
      return setup;
    }

    test('rejected by Bazarr: its reason, at once', () {
      final setup = syncing((s) => s.syncRejected = true);
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.error, isA<SubtitleFixException>());
      expect(
        outcome.message,
        "Bazarr couldn't sync this subtitle: English subtitles synchronization was rejected, original subtitles "
        'left untouched.',
      );
      expect(outcome.took, lessThan(promptly));
      expect(setup.servers.disk, {setup.path: sampleSrt});
    });

    test('done with nothing to move and no history entry: already in sync', () {
      final setup = syncing((s) => s
        ..jobsChangeNothing = true
        ..syncWritesNoHistory = true);
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.error, isNull);
      expect(outcome.result!.inSync, isTrue);
      expect(outcome.took, lessThan(promptly));
    });

    test('done, the file synced, no history entry: fixed', () {
      final setup = syncing((s) => s.syncWritesNoHistory = true);
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.error, isNull);
      expect(outcome.result!.unchanged, isFalse);
      expect(outcome.result!.inPlace, isTrue);
      expect(firstCueStart(setup.servers.disk[setup.path]!), const Duration(milliseconds: 2500));
      expect(outcome.took, lessThan(promptly));
    });

    test('done, the file written a moment after the job said so: fixed', () {
      final setup = syncing((s) => s
        ..syncWritesNoHistory = true
        ..workAfterJob = const Duration(seconds: 3));
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.error, isNull);
      expect(outcome.result!.unchanged, isFalse);
      expect(outcome.took, lessThan(promptly));
    });

    test('done, file and history entry a moment late: fixed', () {
      final setup = syncing((s) => s.workAfterJob = const Duration(seconds: 3));
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.error, isNull);
      expect(outcome.result!.unchanged, isFalse);
      expect(outcome.took, lessThan(promptly));
    });

    for (final history in [true, false]) {
      test('written beside the old file${history ? '' : ', no history entry'}: the new file is the result', () {
        final setup = syncing((s) => s
          ..syncWritesTo = 'en.synced.srt'
          ..syncWritesNoHistory = !history);
        final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
        final written = setup.path.replaceFirst('en.srt', 'en.synced.srt');
        expect(outcome.error, isNull);
        expect(outcome.result!.path, written);
        expect(outcome.result!.inPlace, isFalse);
        expect(outcome.result!.stream?.path, written);
        expect(outcome.took, lessThan(promptly));
      });
    }

    test('still running at the limit: said so, with how far it got', () {
      final setup = syncing((s) => s
        ..jobTime = SubtitleFixLimits.sync + const Duration(minutes: 1)
        ..jobsCount = true);
      final outcome = _run(setup.servers, setup.film, setup.path, const SyncToAudioFix());
      expect(outcome.message, contains('still syncing'));
      expect(outcome.took, lessThan(SubtitleFixLimits.sync + const Duration(minutes: 1)));
    });
  });

  test('nothing in capitals to fix: done after a short look, the file as it was', () {
    final setup = _film();
    final tidy = sampleSrt.replaceFirst('[DOOR SLAMS]', '[door slams]').replaceFirst('WHO IS THERE?', 'Who is there?');
    setup.servers.disk[setup.path] = tidy;
    final outcome = _run(setup.servers, setup.film, setup.path, const UppercaseFix());
    expect(outcome.error, isNull);
    expect(outcome.result!.unchanged, isTrue, reason: 'nothing to fix, not "fixed"');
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

  // Bazarr writing the file well after it answered: done is said only once
  // the app has seen the result. With a queue (Bazarr 1.5) its jobs say
  // when; without one, the file is watched for a bounded time.
  final tidyUps = [
    (
      name: 'fix common errors',
      fix: const CommonErrorsFix() as SubtitleFix,
      suffix: 'en.srt',
      becomes: 'en.srt',
      changed: (String text) => text.contains('I think so, friend.'),
    ),
    (
      name: 'fix ALL CAPS',
      fix: const UppercaseFix(),
      suffix: 'en.srt',
      becomes: 'en.srt',
      changed: (String text) => text.contains('\nWho is there?\n'),
    ),
    (
      name: 'remove hearing-impaired text',
      fix: const RemoveHearingImpairedFix(),
      suffix: 'en.hi.srt',
      becomes: 'en.srt',
      changed: (String text) => !text.contains('[DOOR SLAMS]'),
    ),
  ];
  for (final c in tidyUps) {
    group('${c.name}, written late', () {
      String result(_Setup setup) => setup.path.replaceFirst(c.suffix, c.becomes);

      test("Bazarr's queue runs it for a while: the app waits for the job, then sees the fixed file", () {
        final setup = _film(suffix: c.suffix);
        setup.servers.jobTime = const Duration(seconds: 50);
        final outcome = _run(setup.servers, setup.film, setup.path, c.fix);
        expect(outcome.error, isNull);
        expect(outcome.result!.unchanged, isFalse);
        expect(outcome.result!.stream?.path, result(setup));
        expect(c.changed(setup.servers.disk[result(setup)]!), isTrue);
        final requests = c.fix is CommonErrorsFix ? 2 : 1;
        expect(outcome.took, greaterThanOrEqualTo(setup.servers.jobTime * requests), reason: 'every job waited for');
      });

      test('a Bazarr without a queue, writing within the bounded wait: seen', () {
        final setup = _film(suffix: c.suffix);
        setup.servers
          ..jobsQueue = false
          ..jobTime = const Duration(seconds: 20);
        final outcome = _run(setup.servers, setup.film, setup.path, c.fix);
        expect(outcome.error, isNull);
        expect(outcome.result!.unchanged, isFalse);
        expect(outcome.result!.stream?.path, result(setup));
        expect(c.changed(setup.servers.disk[result(setup)]!), isTrue);
      });

      test('a Bazarr without a queue that never writes: "nothing changed" after the bounded wait, never "fixed"', () {
        final setup = _film(suffix: c.suffix);
        setup.servers
          ..jobsQueue = false
          ..jobsDoNothing = true;
        final outcome = _run(setup.servers, setup.film, setup.path, c.fix);
        expect(outcome.error, isNull);
        expect(outcome.result!.unchanged, isTrue);
        expect(outcome.result!.path, setup.path);
        expect(outcome.took, greaterThanOrEqualTo(SubtitleFixLimits.unconfirmed));
        expect(
          outcome.took,
          lessThan(SubtitleFixLimits.unconfirmed * (c.fix is CommonErrorsFix ? 2 : 1) + const Duration(seconds: 30)),
        );
      });

      test("Bazarr's job still running past the limit: said so, not fixed", () {
        final setup = _film(suffix: c.suffix);
        setup.servers.jobTime = SubtitleFixLimits.tidy + const Duration(minutes: 3);
        final outcome = _run(setup.servers, setup.film, setup.path, c.fix);
        expect(outcome.message, contains('still working'));
        expect(outcome.took, lessThan(SubtitleFixLimits.whole(c.fix)));
      });

      test("Bazarr's job fails: its message, the file untouched", () {
        final setup = _film(suffix: c.suffix);
        setup.servers.jobsFail = true;
        final outcome = _run(setup.servers, setup.film, setup.path, c.fix);
        expect(outcome.message, contains("couldn't do this: The tool failed on this file"));
        expect(setup.servers.disk, {setup.path: sampleSrt});
      });
    });
  }

  test('common errors: the second request goes once the first has finished, and both are in the result', () {
    final setup = _film();
    setup.servers.jobTime = const Duration(seconds: 30);
    final outcome = _run(setup.servers, setup.film, setup.path, const CommonErrorsFix());
    expect(outcome.error, isNull);
    final calls = setup.servers.bazarrCalls.map((c) => c.action ?? '${c.method} ${c.path}').toList();
    final first = calls.indexOf('OCR_fixes');
    final second = calls.indexOf('common');
    expect(first, lessThan(second));
    // The first job asked after until it was done, before the second went.
    final between = setup.servers.bazarrCalls.sublist(first + 1, second);
    expect(between.where((c) => c.path == 'system/jobs').length, greaterThan(1));
    expect(setup.servers.jobs.map((j) => j['status']), everyElement('completed'));
    final text = setup.servers.disk[setup.path]!;
    expect(text, contains('I think so, friend.'), reason: 'the OCR fix (l to I) and the spacing fix');
  });

  test('a translation Bazarr makes but the server never lists: reported as not listed, not as switched on', () {
    final setup = _film();
    setup.servers.refreshFails = true;
    final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
    expect(outcome.error, isNull);
    expect(outcome.result!.notListed, isTrue);
    expect(outcome.result!.unchanged, isFalse);
  });

  group('translate, following its job', () {
    const throttled =
        'Google Translate API error: Server Error: You made too many requests to the server.According to google, you '
        'are allowed to make 5 requests per second';

    test("Bazarr's job fails: Bazarr's own reason, not the setup hint", () {
      final setup = _film();
      setup.servers
        ..jobsFail = true
        ..jobTime = const Duration(seconds: 20)
        ..jobError = 'Google translation failed for 8/8 line(s) (TooManyRequests)';
      final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
      expect(
        outcome.message,
        "Bazarr couldn't translate this subtitle: Google translation failed for 8/8 line(s) (TooManyRequests)",
      );
      expect(outcome.took, lessThan(const Duration(minutes: 1)), reason: 'said when the job failed');
    });

    test('its job stuck at 0 lines: the translator is not answering, in its words, after the limit', () {
      final setup = _film();
      setup.servers
        ..jobTime = const Duration(hours: 1)
        ..jobRetrying = throttled;
      final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
      expect(outcome.message, startsWith("Bazarr's translator isn't answering (Google Translate API error"));
      expect(outcome.message, isNot(contains('set up')));
      expect(outcome.took, greaterThanOrEqualTo(SubtitleFixLimits.translate));
      expect(outcome.took, lessThan(SubtitleFixLimits.translate + const Duration(minutes: 1)));
    });

    test('a job that keeps counting lines past the limit is waited for, its progress told', () {
      final setup = _film();
      setup.servers
        ..jobsCount = true
        ..jobTime = SubtitleFixLimits.translate * 2;
      final seen = <double>{};
      final outcome = _run(
        setup.servers,
        setup.film,
        setup.path,
        const TranslateFix('nl'),
        listen: (container) => container.listen(subtitleFixProgressProvider, (_, all) => seen.addAll(all.values)),
      );
      expect(outcome.error, isNull);
      expect(outcome.result!.path, endsWith('.nl.srt'));
      expect(outcome.took, greaterThanOrEqualTo(setup.servers.jobTime));
      expect(seen.where((v) => v > 0 && v < 1), isNotEmpty, reason: 'how far it is, for the notice');
    });

    test('a translation of this kind already retrying: Bazarr starts no second job, the app follows that one', () {
      final setup = _film();
      setup.servers
        // What Bazarr does with the same translation asked again: no job of
        // its own, no file.
        ..translatorSetUp = false
        ..jobs.add({
          'job_id': 63,
          'job_name': 'Translating from EN to NL using Google Translate',
          'status': 'running',
          'progress_value': 0,
          'progress_max': 1529,
          'progress_message': throttled,
        });
      final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
      expect(outcome.message, startsWith("Bazarr's translator isn't answering (Google Translate API error"));
      expect(outcome.message, isNot(contains('set up')));
    });

    test('its job done without a file: said so at once', () {
      final setup = _film();
      setup.servers
        ..jobsDoNothing = true
        ..jobTime = const Duration(seconds: 30);
      final outcome = _run(setup.servers, setup.film, setup.path, const TranslateFix('nl'));
      expect(outcome.message, contains('finished translating but wrote no file'));
      expect(outcome.took, lessThan(const Duration(minutes: 1)));
    });
  });

  group('a move in time made by the app (an admin): the file keeps its name', () {
    for (final suffix in ['en.srt', 'en.hi.srt', 'en.sdh.srt', 'en.forced.srt', 'eng.0.srt']) {
      test('<video>.$suffix stays <video>.$suffix', () {
        final setup = _film(suffix: suffix);
        final outcome = _run(setup.servers, setup.film, setup.path, const ShiftFix(Duration(milliseconds: -750)));
        expect(outcome.error, isNull);
        expect(outcome.plan!.throughBazarr(const ShiftFix(Duration.zero)), isFalse, reason: 'made by the app');
        expect(setup.servers.jellyfinFileCalls, [
          'delete ${setup.path}',
          'upload ${setup.path}',
        ], reason: 'the old file first: Jellyfin never writes over one');
        expect(setup.servers.disk.keys, [setup.path]);
        expect(firstCueStart(setup.servers.disk[setup.path]!), const Duration(milliseconds: 250));
        expect(outcome.result!.path, setup.path);
        expect(outcome.result!.stream?.path, setup.path);
        expect(outcome.result!.inPlace, isTrue);
      });
    }

    test('frame rate too', () {
      final setup = _film();
      final outcome = _run(setup.servers, setup.film, setup.path, const FrameRateFix(25, 23.976));
      expect(outcome.error, isNull);
      expect(setup.servers.disk.keys, [setup.path]);
      // 1000 ms x 25 / 23.976, rounded down by the app's own maths.
      expect(firstCueStart(setup.servers.disk[setup.path]!).inMilliseconds, inInclusiveRange(1042, 1043));
    });

    test('the upload fails after the old file went: the old text is put back under its name', () {
      final setup = _film();
      setup.servers.uploadFailures = 1;
      final outcome = _run(setup.servers, setup.film, setup.path, const ShiftFix(Duration(seconds: 2)));
      expect(outcome.message, contains('refused'));
      expect(setup.servers.disk, {setup.path: sampleSrt});
    });

    test('hearing-impaired lines removed by the app: the name without the tag', () {
      final setup = _film(suffix: 'en.hi.srt', bazarrKnows: false);
      final outcome = _run(setup.servers, setup.film, setup.path, const RemoveHearingImpairedFix());
      expect(outcome.error, isNull);
      final plain = setup.path.replaceFirst('.en.hi.srt', '.en.srt');
      expect(setup.servers.disk.keys, [plain]);
      expect(setup.servers.disk[plain], isNot(contains('[DOOR SLAMS]')));
      expect(outcome.result!.stream?.path, plain);
    });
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
