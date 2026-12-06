// A film's page offers its versions, its audio and its quality even when the
// film has no subtitles at all. The page used to hand the header its streams
// only when there were audio tracks AND subtitle tracks, so a film without
// subtitles - the test library's "Versions" film among them - showed no
// version picker, no audio picker and no "4K HDR" on its metadata line.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';

import 'harness/screen_app.dart';

Finder _picker(TrackPickerKind kind) => find.byWidgetPredicate(
  (w) => w is TrackPickerButton && w.kind == kind && !w.standIn,
);

void main() {
  renderScreen(
    'film with versions and no subtitles',
    sizes: const [ScreenSize.desktop, ScreenSize.tv],
    (r) async {
      final film = r.cat.byId['movie-0']!;
      final source = film.mediaSources!.first;
      final noSubtitles = [
        for (final stream in source.mediaStreams!)
          if (stream.type != MediaStreamType.subtitle) stream,
      ];
      r.cat.byId['movie-0'] = film.copyWith(
        mediaStreams: noSubtitles,
        mediaSources: [
          source.copyWith(
            id: 'movie-0',
            name: '4K HEVC',
            mediaStreams: noSubtitles,
          ),
          source.copyWith(
            id: 'movie-0-720',
            name: '720p',
            mediaStreams: noSubtitles,
          ),
        ],
      );

      await r.open('/details?id=movie-0');
      await r.settle();

      expect(
        _picker(TrackPickerKind.version),
        findsOneWidget,
        reason: 'two versions are a choice',
      );
      expect(
        _picker(TrackPickerKind.audio),
        findsOneWidget,
        reason: 'the film has audio tracks',
      );
    },
  );

  renderScreen(
    'film with one version and no subtitles',
    sizes: const [ScreenSize.desktop],
    (r) async {
      final film = r.cat.byId['movie-0']!;
      final source = film.mediaSources!.first;
      final noSubtitles = [
        for (final stream in source.mediaStreams!)
          if (stream.type != MediaStreamType.subtitle) stream,
      ];
      r.cat.byId['movie-0'] = film.copyWith(
        mediaStreams: noSubtitles,
        mediaSources: [source.copyWith(mediaStreams: noSubtitles)],
      );

      await r.open('/details?id=movie-0');
      await r.settle();

      // One version is a fact on the metadata line, not a picker.
      expect(_picker(TrackPickerKind.version), findsNothing);
      expect(
        find.textContaining('HDR'),
        findsWidgets,
        reason: "the film's quality on its metadata line",
      );
    },
  );
}
