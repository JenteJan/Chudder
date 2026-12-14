// A Bazarr action picked in the player, to the end: the fix is made through
// the fake Bazarr, the player's track list is read again from the fake
// Jellyfin, the fixed subtitle is switched on (read afresh, not from the
// player's copy of the old file), and the notice says how it went.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';

import 'dpad/dpad_walk.dart';
import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';

void main() {
  // Bazarr takes a while, as it does: a queued job lands some time after it
  // was asked; a tidy-up answers once it has run.
  void job(FakeSubtitleServers s) => s.jobTime = const Duration(seconds: 40);
  void slowAnswer(FakeSubtitleServers s) => s.latencyFor['PATCH subtitles'] = const Duration(seconds: 10);
  final cases = [
    (name: 'sync', fix: const SyncToAudioFix() as SubtitleFix, suffix: 'en.srt', becomes: 'en.srt', slow: job),
    (name: 'common errors', fix: const CommonErrorsFix(), suffix: 'en.srt', becomes: 'en.srt', slow: slowAnswer),
    (name: 'ALL CAPS', fix: const UppercaseFix(), suffix: 'en.srt', becomes: 'en.srt', slow: slowAnswer),
    (name: 'translate', fix: const TranslateFix('nl'), suffix: 'en.srt', becomes: 'nl.srt', slow: job),
    (
      name: 'hearing-impaired text',
      fix: const RemoveHearingImpairedFix(),
      suffix: 'en.hi.srt',
      becomes: 'en.srt',
      slow: slowAnswer,
    ),
  ];

  for (final c in cases) {
    testWidgets('${c.name} from the player: the fixed file is switched on, read afresh', (tester) async {
      final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
      final servers = FakeSubtitleServers([film]);
      final path = servers.addSubtitle(film, c.suffix, sampleSrt);
      c.slow(servers);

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
      final container = ProviderScope.containerOf(page);
      final localized = AppLocalizations.of(page);
      final sub = container.read(playBackModel)!.subStreams!.firstWhere((s) => s.path == path);

      bool? worked;
      servers.run(() => applySubtitleFixInPlayer(container, localized, sub, c.fix)).then((value) => worked = value);
      for (var i = 0; i < 600 && worked == null; i++) {
        await tester.pump(const Duration(seconds: 1));
      }

      expect(worked, isTrue);
      final playing = container.read(playBackModel)!;
      final on = playing.mediaStreams!.currentSubStream!;
      expect(on.path, '/m/The Film/The Film.${c.becomes}', reason: 'the fixed subtitle is the one on');
      expect(servers.disk[on.path], isNot(sampleSrt));
      expect(
        (container.read(videoPlayerProvider) as FakePlayerWrapper).forgotSubtitles,
        greaterThan(0),
        reason: 'the player reads the file again rather than replaying its old copy',
      );
      expect(find.text(localized.subtitleFixDone), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('a sync past its limit from the player: the notice says so, the old track stays on', (tester) async {
    final film = FakeVideo.movie(itemId: 'film', title: 'The Film', folder: '/m/The Film', baseName: 'The Film');
    final servers = FakeSubtitleServers([film]);
    final path = servers.addSubtitle(film, 'en.srt', sampleSrt);
    servers.jobsDoNothing = true;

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
    final container = ProviderScope.containerOf(page);
    final localized = AppLocalizations.of(page);
    final sub = container.read(playBackModel)!.subStreams!.firstWhere((s) => s.path == path);

    bool? worked;
    servers
        .run(() => applySubtitleFixInPlayer(container, localized, sub, const SyncToAudioFix()))
        .then((value) => worked = value);
    for (var i = 0; i < 60 * 12 && worked == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(worked, isFalse);
    expect(find.textContaining("didn't finish syncing this subtitle in time"), findsOneWidget);
    expect(container.read(playBackModel)!.mediaStreams!.currentSubStream!.path, path);
    expect(servers.disk[path], sampleSrt);
    await tester.pump(const Duration(seconds: 10));
  });
}
