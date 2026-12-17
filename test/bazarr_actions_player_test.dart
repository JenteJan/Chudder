// A Bazarr action picked in the player, to the end: the fix is made through
// the fake Bazarr, the player's track list is read again from the fake
// Jellyfin, the fixed subtitle is switched on (read afresh, not from the
// player's copy of the old file), and the notice says how it went.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';

import 'dpad/dpad_walk.dart';
import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';

typedef _Player = ({ProviderContainer container, AppLocalizations localized});

/// The player with [path] on, the app's notices shown over it.
Future<_Player> _player(WidgetTester tester, FakeSubtitleServers servers, FakeVideo film, String path) async {
  late BuildContext page;
  await pumpDpad(
    tester,
    overrides: await playerOverrides(servers, film, path),
    child: Builder(
      builder: (context) {
        page = context;
        FladderSnack.setContext(context);
        return const SizedBox.expand();
      },
    ),
  );
  return (container: ProviderScope.containerOf(page), localized: AppLocalizations.of(page));
}

/// Starts [fix] on the file at [path] the way the player's menu does - not
/// waited for - and returns its outcome once it is over, on test time.
Future<bool?> _fixAndWait(
  WidgetTester tester,
  FakeSubtitleServers servers,
  _Player player,
  String path,
  SubtitleFix fix, {
  void Function()? meanwhile,
  void Function()? every,
  Duration limit = const Duration(minutes: 12),
}) async {
  final sub = player.container.read(playBackModel)!.subStreams!.firstWhere((s) => s.path == path);
  bool? worked;
  servers
      .run(() => applySubtitleFixInPlayer(player.container, player.localized, sub, fix))
      .then((value) => worked = value);
  await tester.pump(const Duration(seconds: 1));
  meanwhile?.call();
  for (var i = 0; i < limit.inSeconds && worked == null; i++) {
    await tester.pump(const Duration(seconds: 1));
    every?.call();
  }
  return worked;
}

void main() {
  // Bazarr takes a while, as it does: a queued job lands some time after it
  // was asked, and a tidy-up can be written well after Bazarr answered - the
  // app says done only once it has seen the result.
  void job(FakeSubtitleServers s) => s.jobTime = const Duration(seconds: 40);
  void late(FakeSubtitleServers s) => s
    ..latencyFor['PATCH subtitles'] = const Duration(seconds: 10)
    ..jobTime = const Duration(seconds: 40);
  final cases = [
    (name: 'sync', fix: const SyncToAudioFix() as SubtitleFix, suffix: 'en.srt', becomes: 'en.srt', slow: job),
    (name: 'common errors', fix: const CommonErrorsFix(), suffix: 'en.srt', becomes: 'en.srt', slow: late),
    (name: 'ALL CAPS', fix: const UppercaseFix(), suffix: 'en.srt', becomes: 'en.srt', slow: late),
    (name: 'translate', fix: const TranslateFix('nl'), suffix: 'en.srt', becomes: 'nl.srt', slow: job),
    (
      name: 'hearing-impaired text',
      fix: const RemoveHearingImpairedFix(),
      suffix: 'en.hi.srt',
      becomes: 'en.srt',
      slow: late,
    ),
  ];

  for (final c in cases) {
    testWidgets('${c.name} from the player: the fixed file is switched on, read afresh', (tester) async {
      final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
      final servers = FakeSubtitleServers([film]);
      final path = servers.addSubtitle(film, c.suffix, sampleSrt);
      c.slow(servers);
      final player = await _player(tester, servers, film, path);

      expect(await _fixAndWait(tester, servers, player, path, c.fix), isTrue);
      final on = player.container.read(playBackModel)!.mediaStreams!.currentSubStream!;
      expect(on.path, '/m/The Film/The Film.${c.becomes}', reason: 'the fixed subtitle is the one on');
      expect(servers.disk[on.path], isNot(sampleSrt));
      expect(
        (player.container.read(videoPlayerProvider) as FakePlayerWrapper).forgotSubtitles,
        greaterThan(0),
        reason: 'the player reads the file again rather than replaying its old copy',
      );
      expect(find.text(player.localized.subtitleFixDone), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('a sync past its limit from the player: the notice says so, the old track stays on', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers.jobsDoNothing = true;
    final player = await _player(tester, servers, film, path);

    expect(await _fixAndWait(tester, servers, player, path, const SyncToAudioFix()), isFalse);
    expect(find.textContaining("didn't finish syncing this subtitle in time"), findsOneWidget);
    expect(player.container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, path);
    expect(servers.disk[path], sampleSrt);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a translation the server does not list: said so, the old track stays on', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers.refreshFails = true;
    final player = await _player(tester, servers, film, path);

    final worked = await _fixAndWait(tester, servers, player, path, const TranslateFix('nl'));
    expect(worked, isFalse);
    expect(find.text(player.localized.subtitleFixDonePending('The Film.nl.srt')), findsOneWidget);
    expect(find.text(player.localized.subtitleFixDone), findsNothing);
    expect(player.container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, path);
    await tester.pump(const Duration(seconds: 12));
  });

  testWidgets('nothing in capitals to fix: said so, the track as it was', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    const tidy = '1\n00:00:01,000 --> 00:00:03,000\nWho is there?\n';
    final path = servers.addSubtitle(film, 'en.srt', tidy);
    final player = await _player(tester, servers, film, path);

    final worked = await _fixAndWait(tester, servers, player, path, const UppercaseFix());
    expect(worked, isFalse);
    expect(find.text(player.localized.subtitleFixNothingChanged), findsOneWidget);
    expect(find.text(player.localized.subtitleFixDone), findsNothing);
    expect(player.container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, path);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the player closed while a fix runs: it still lands, and the pages are told', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers.jobTime = const Duration(seconds: 40);
    final player = await _player(tester, servers, film, path);

    await _fixAndWait(
      tester,
      servers,
      player,
      path,
      const UppercaseFix(),
      meanwhile: () => player.container.read(playBackModel.notifier).state = null,
    );
    expect(find.text(player.localized.subtitleFixDone), findsOneWidget);
    expect(servers.disk[path], contains('\nWho is there?\n'));
    expect(player.container.read(subtitleChangeProvider)?.itemId, 'film');
    expect(player.container.read(subtitleFixesRunningProvider), isEmpty);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a second fix for a file still being fixed: not started, said so', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers.jobTime = const Duration(seconds: 40);
    final player = await _player(tester, servers, film, path);
    final sub = player.container.read(playBackModel)!.subStreams!.firstWhere((s) => s.path == path);

    bool? second;
    final first = await _fixAndWait(
      tester,
      servers,
      player,
      path,
      const UppercaseFix(),
      meanwhile: () => servers
          .run(() => applySubtitleFixInPlayer(player.container, player.localized, sub, const CommonErrorsFix()))
          .then((value) => second = value),
    );
    expect(first, isTrue);
    expect(second, isFalse);
    expect(servers.toolCalls.map((c) => c.action), ['fix_uppercase']);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a fix for a track that is not on: listed, the track on stays on', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final on = servers.addSubtitle(film, 'en.srt', sampleSrt);
    final other = servers.addSubtitle(film, 'de.srt', sampleSrt);
    final player = await _player(tester, servers, film, on);

    final worked = await _fixAndWait(tester, servers, player, other, const UppercaseFix());
    expect(worked, isTrue);
    expect(player.container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, on);
    expect(servers.disk[other], contains('\nWho is there?\n'));
    await tester.pump(const Duration(seconds: 6));
  });
  testWidgets("a translation's notice says how far Bazarr's job is", (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers
      ..jobsCount = true
      ..jobTime = const Duration(minutes: 4);
    final player = await _player(tester, servers, film, path);

    final percents = <String>{};
    final worked = await _fixAndWait(
      tester,
      servers,
      player,
      path,
      const TranslateFix('nl'),
      meanwhile: () {},
      every: () {
        for (final text in find.textContaining('%').evaluate().map((e) => (e.widget as Text).data ?? '')) {
          percents.add(text);
        }
      },
    );
    expect(worked, isTrue);
    // Three lines to translate: a third, then two thirds of the way.
    expect(percents, contains(player.localized.subtitleFixWithProgress(player.localized.subtitleFixTranslating, 33)));
    expect(percents, contains(player.localized.subtitleFixWithProgress(player.localized.subtitleFixTranslating, 66)));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets("a translator that isn't answering: the notice says so in Bazarr's words", (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers
      ..jobTime = const Duration(minutes: 6)
      ..jobRetrying = 'Server Error: You made too many requests to the server.';
    final player = await _player(tester, servers, film, path);

    expect(await _fixAndWait(tester, servers, player, path, const TranslateFix('nl')), isFalse);
    expect(find.textContaining("translator isn't answering (Server Error: You made too many requests"), findsOneWidget);
    expect(find.textContaining('set up'), findsNothing);
    expect(player.container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, path);
    // Bazarr's job runs on after the app stopped waiting.
    await tester.pump(const Duration(minutes: 4));
  });
}
