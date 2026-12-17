// The timing check against a fake Jellyfin and Bazarr, on fake time: a file
// made for another release is found against the track inside the video, the
// fix it recommends goes to Bazarr as its own mods and puts the file right,
// a correct file gets no warning, the slow read of the track inside the video
// happens once, and a check stopped half-way leaves nothing behind. Then the
// wide sync after Bazarr refused the ordinary one.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/subtitles/bazarr_client.dart';
import 'package:chudder/providers/subtitles/subtitle_fix_service.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_check.dart';
import 'package:chudder/util/background_work.dart';

import 'helpers/fake_subtitle_servers.dart';

const _pal = SubtitleRatePair(25, 23.976);

typedef _Setup = ({FakeSubtitleServers servers, FakeVideo film, String path});

/// A film with an English text track inside it, and an .en.srt next to it
/// timed `video = file * rate.scale + offset`.
_Setup _film({SubtitleRatePair rate = const SubtitleRatePair(1, 1), double offset = 0}) {
  final film = FakeVideo.movie(
    itemId: 'film',
    title: 'The Film',
    folder: '/media/movies/The Film (2008)',
    baseName: 'The Film (2008)',
    bazarrId: 7,
    embedded: ['eng'],
  );
  final servers = FakeSubtitleServers([film]);
  final reference = filmLineStarts(lines: 600, from: 120);
  servers.embeddedText[film.itemId] = {0: srtAt(reference)};
  final file = [for (final t in reference) (t - offset) / rate.scale].where((t) => t >= 0);
  final path = servers.addSubtitle(film, 'en.srt', srtAt(file));
  return (servers: servers, film: film, path: path);
}

/// Runs [body] against [setup]'s servers on fake time, to its end.
T _run<T>(
  _Setup setup,
  Future<T> Function(ProviderContainer container) body, {
  bool admin = true,
  List<Override> extra = const [],
}) {
  return fakeAsync((time) {
    final container = ProviderContainer(
      overrides: [...setup.servers.overrides(admin: admin, manageSubtitles: admin), ...extra],
    );
    T? result;
    Object? error;
    var done = false;
    setup.servers
        .run(() => body(container))
        .then<void>((value) => result = value, onError: (Object e) => error = e)
        .whenComplete(() => done = true);
    while (!done && time.elapsed < const Duration(minutes: 30)) {
      time.elapse(const Duration(milliseconds: 250));
    }
    container.dispose();
    expect(done, isTrue);
    if (error != null) throw error!;
    return result as T;
  });
}

void main() {
  setUp(() => backgroundWorkInline = true);
  tearDown(() => backgroundWorkInline = false);

  group('pickTimingReference', () {
    MediaStream stream(int index, String codec, String language, {bool external = false, bool forced = false}) =>
        MediaStream(
          type: MediaStreamType.subtitle,
          index: index,
          codec: codec,
          language: language,
          isExternal: external,
          isForced: forced,
        );

    test('a text track inside the video first, the file\'s language first', () {
      final streams = [
        stream(1, 'PGSSUB', 'eng'),
        stream(2, 'subrip', 'fre'),
        stream(3, 'ass', 'eng'),
        stream(9, 'subrip', 'eng', external: true),
      ];
      expect(pickTimingReference(streams, language: 'eng')!.index, 3);
      expect(pickTimingReference(streams, language: 'dut')!.index, 2);
    });

    test('else PGS of the language, else any PGS; never a forced track, a file or a DVD picture', () {
      final streams = [
        stream(1, 'PGSSUB', 'fre'),
        stream(2, 'hdmv_pgs_subtitle', 'eng'),
        stream(3, 'subrip', 'eng', forced: true),
        stream(4, 'dvd_subtitle', 'eng'),
        stream(9, 'subrip', 'eng', external: true),
      ];
      expect(pickTimingReference(streams, language: 'eng')!.index, 2);
      expect(pickTimingReference(streams, language: 'ger')!.index, 1);
      expect(
        pickTimingReference([stream(4, 'dvd_subtitle', 'eng'), stream(9, 'subrip', 'eng', external: true)]),
        isNull,
      );
    });
  });

  test('a file made for a 25 fps release, 72 s off: found, fixed through Bazarr\'s own mods, then it fits', () {
    final setup = _film(rate: _pal, offset: -72.04);
    final file = setup.servers.fileRef(setup.film, setup.path);
    final (before, after, tools) = _run(setup, (container) async {
      final checks = container.read(subtitleTimingChecksProvider.notifier);
      await checks.start(file);
      final before = container.read(subtitleTimingChecksProvider)[file.fixKey]!;
      final service = container.read(subtitleFixServiceProvider);
      final plan = await service.plan(file);
      final fix = speedAndShiftFixOf(before.verdict!)!;
      // Bazarr's mods even for an account that may upload: the file keeps
      // its name, and Bazarr knows what was done to it.
      expect(plan.throughBazarr(fix), isTrue);
      await service.apply(plan, fix);
      final after = await checks.recheck(file);
      return (before, after!, setup.servers.toolCalls.map((c) => c.action).toList());
    });
    expect(before.phase, SubtitleTimingCheckPhase.done);
    expect(before.reference!.index, 1);
    expect(before.verdict!.state, SubtitleTimingState.off);
    expect(before.verdict!.best!.rate, _pal);
    expect(before.verdict!.best!.offset, closeTo(-72.04, 0.01));
    // Bazarr 1.6.3: change_FPS multiplies every time by from/to, then
    // shift_offset adds (negative is earlier).
    expect(tools, ['change_FPS(from=25,to=23.976)', 'shift_offset(h=0,m=-1,s=-12,ms=-40)']);
    expect(after.verdict!.state, SubtitleTimingState.fits);
    expect(after.verdict!.best!.offset.abs(), lessThan(0.01));
    // The track inside the video was read once, for both checks.
    expect(setup.servers.embeddedReads, 1);
  });

  test('a correct file fits: no fix offered', () {
    final setup = _film();
    final file = setup.servers.fileRef(setup.film, setup.path);
    final check = _run(setup, (container) async {
      await container.read(subtitleTimingChecksProvider.notifier).start(file);
      return container.read(subtitleTimingChecksProvider)[file.fixKey]!;
    });
    expect(check.verdict!.state, SubtitleTimingState.fits);
    expect(speedAndShiftFixOf(check.verdict!), isNull);
  });

  test('a file only shifted: a shift alone, no speed change', () {
    final setup = _film(offset: 2.5);
    final file = setup.servers.fileRef(setup.film, setup.path);
    final tools = _run(setup, (container) async {
      final checks = container.read(subtitleTimingChecksProvider.notifier);
      await checks.start(file);
      final service = container.read(subtitleFixServiceProvider);
      final fix = speedAndShiftFixOf(container.read(subtitleTimingChecksProvider)[file.fixKey]!.verdict!)!;
      await service.apply(await service.plan(file), fix);
      return setup.servers.toolCalls.map((c) => c.action).toList();
    });
    expect(tools, ['shift_offset(h=0,m=0,s=2,ms=500)']);
  });

  test('the menu closed while the server extracts the track: the check stops and leaves nothing; '
      'a check done is kept and not run again', () {
    final setup = _film(rate: _pal, offset: -72.04);
    setup.servers.embeddedDelay = const Duration(seconds: 30);
    final file = setup.servers.fileRef(setup.film, setup.path);
    final (cancelled, kept, reads) = _run(setup, (container) async {
      final checks = container.read(subtitleTimingChecksProvider.notifier);
      final first = checks.start(file);
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(container.read(subtitleTimingChecksProvider)[file.fixKey]!.running, isTrue);
      checks.cancel(file.fixKey);
      await first;
      final cancelled = container.read(subtitleTimingChecksProvider)[file.fixKey];
      await Future<void>.delayed(const Duration(minutes: 1));
      await checks.start(file);
      final kept = container.read(subtitleTimingChecksProvider)[file.fixKey]!;
      final reads = setup.servers.embeddedReads;
      await checks.start(file);
      return (cancelled, kept, reads);
    });
    expect(cancelled, isNull);
    expect(kept.verdict!.off, isTrue);
    expect(reads, setup.servers.embeddedReads, reason: 'opened again: from what was kept');
  });

  test('the menu opened and closed while the player checks in the background: the player\'s check goes on', () {
    final setup = _film(rate: _pal, offset: -72.04);
    setup.servers.embeddedDelay = const Duration(seconds: 30);
    final file = setup.servers.fileRef(setup.film, setup.path);
    final (afterMenu, done) = _run(setup, (container) async {
      final checks = container.read(subtitleTimingChecksProvider.notifier);
      final background = checks.start(file, background: true);
      await Future<void>.delayed(const Duration(seconds: 5));
      // Two menus open and close; the player still wants it.
      unawaited(checks.start(file));
      unawaited(checks.start(file));
      await Future<void>.delayed(const Duration(seconds: 1));
      checks
        ..cancel(file.fixKey)
        ..cancel(file.fixKey);
      final afterMenu = container.read(subtitleTimingChecksProvider)[file.fixKey];
      await background;
      return (afterMenu, container.read(subtitleTimingChecksProvider)[file.fixKey]);
    });
    expect(afterMenu?.running, isTrue);
    expect(done!.verdict!.off, isTrue);
  });

  test('the player moves on while a menu looks: the menu\'s check goes on; both gone, it stops', () {
    final setup = _film(rate: _pal, offset: -72.04);
    setup.servers.embeddedDelay = const Duration(seconds: 30);
    final file = setup.servers.fileRef(setup.film, setup.path);
    final (afterPlayer, afterBoth) = _run(setup, (container) async {
      final checks = container.read(subtitleTimingChecksProvider.notifier);
      final background = checks.start(file, background: true);
      await Future<void>.delayed(const Duration(seconds: 5));
      unawaited(checks.start(file));
      checks.cancel(file.fixKey, background: true);
      final afterPlayer = container.read(subtitleTimingChecksProvider)[file.fixKey];
      checks.cancel(file.fixKey);
      await background;
      return (afterPlayer, container.read(subtitleTimingChecksProvider)[file.fixKey]);
    });
    expect(afterPlayer?.running, isTrue);
    expect(afterBoth, isNull);
  });

  group('a Blu-ray picture track to compare with, from the menu', () {
    _Setup pictures() {
      final setup = _film(rate: _pal, offset: -72.04);
      setup.film.embeddedPictures = true;
      final reference = filmLineStarts(lines: 600, from: 120);
      setup.servers.embeddedBytes[setup.film.itemId] = {0: supAt(reference)};
      return setup;
    }

    SubtitleTimingCheck? checkOn(_Setup setup, ConnectionState network) {
      final file = setup.servers.fileRef(setup.film, setup.path);
      return _run(
        setup,
        (container) async {
          final checks = container.read(subtitleTimingChecksProvider.notifier);
          await checks.start(file);
          return container.read(subtitleTimingChecksProvider)[file.fixKey];
        },
        extra: [
          connectivityStatusProvider.overrideWith(() => _Network(network)),
          // Away from home: the menu checks anyway, being asked.
          serverOnLocalNetworkProvider.overrideWithValue(() async => false),
        ],
      );
    }

    test('on mobile data: not downloaded, and the menu says why', () {
      final setup = pictures();
      final check = checkOn(setup, ConnectionState.mobile);
      expect(setup.servers.embeddedReads, 0);
      expect(check!.phase, SubtitleTimingCheckPhase.picturesHeld);
      expect(check.running, isFalse);
    });

    test('on any wifi: read as it streams, and the file found off', () {
      final setup = pictures();
      final check = checkOn(setup, ConnectionState.wifi);
      expect(setup.servers.embeddedReads, 1);
      expect(check!.verdict!.off, isTrue);
      expect(check.verdict!.best!.rate, _pal);
    });
  });

  test('no track inside the video to compare with: nothing to say, nothing read', () {
    final setup = _film();
    setup.servers.embeddedText.clear();
    final file = setup.servers.fileRef(setup.film, setup.path);
    final check = _run(setup, (container) async {
      await container.read(subtitleTimingChecksProvider.notifier).start(file);
      return container.read(subtitleTimingChecksProvider)[file.fixKey]!;
    });
    // The track is listed but the server cannot hand it over.
    expect(check.phase, SubtitleTimingCheckPhase.failed);
    expect(check.verdict, isNull);
  });

  group('Bazarr refusing the sync', () {
    _Setup refusing() {
      final setup = _film(rate: _pal, offset: -72.04);
      setup.servers
        ..jobTime = const Duration(seconds: 40)
        ..syncRejectedUnlessWide = true;
      return setup;
    }

    test('the ordinary sync: refused, as a refusal the menu can offer the wide sync for', () {
      final setup = refusing();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final error = _run(setup, (container) async {
        final service = container.read(subtitleFixServiceProvider);
        try {
          await service.apply(await service.plan(file), const SyncToAudioFix());
          return null;
        } catch (error) {
          return error;
        }
      });
      expect(error, isA<SubtitleSyncRefused>().having((e) => e.wide, 'wide', isFalse));
      expect(setup.servers.toolCalls.single.fields.containsKey('max_offset_seconds'), isFalse);
    });

    test('the wide sync: Bazarr asked to try other frame rates and up to five minutes off', () {
      final setup = refusing();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final result = _run(setup, (container) async {
        final service = container.read(subtitleFixServiceProvider);
        return service.apply(await service.plan(file), const SyncToAudioFix(wide: true));
      });
      expect(result.unchanged, isFalse);
      final call = setup.servers.toolCalls.single;
      expect(call.action, 'sync');
      for (final MapEntry(:key, :value) in BazarrClient.wideSyncOptions.entries) {
        expect(call.fields[key], value, reason: key);
      }
      expect(call.fields['quality_max_offset_seconds'], '300');
      expect(call.fields['no_fix_framerate'], 'False');
    });

    test('a refusal is kept for the file\'s menu, through a check of it', () {
      final setup = refusing();
      final file = setup.servers.fileRef(setup.film, setup.path);
      final check = _run(setup, (container) async {
        final checks = container.read(subtitleTimingChecksProvider.notifier)..syncRefused(file.fixKey);
        await checks.start(file);
        return container.read(subtitleTimingChecksProvider)[file.fixKey]!;
      });
      expect(check.syncRefused, isTrue);
      expect(check.verdict!.off, isTrue);
    });
  });
}

class _Network extends ConnectivityStatus {
  _Network(this.connection);
  final ConnectionState connection;

  @override
  ConnectionState build() => connection;
}
