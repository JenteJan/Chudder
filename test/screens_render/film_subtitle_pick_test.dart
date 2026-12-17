// A subtitle picked on a film's page shows on its chip, and a later pick -
// Off included - replaces it. The film's provider held each pick, but the
// page was never told: the film with the new pick equals the film without it
// (items compare by id) and Riverpod 3 only passes on a state that is not
// `==` the last one. The chip showed whatever the page last rebuilt with -
// French on "Cure", whatever was picked after.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';

import 'harness/screen_app.dart';

Finder _subtitlePicker() => find.byWidgetPredicate(
  (w) =>
      w is TrackPickerButton &&
      w.kind == TrackPickerKind.subtitle &&
      !w.standIn,
);

Future<void> _pick(ScreenRender r, String entry) async {
  await r.tester.tap(_subtitlePicker());
  await r.settle(rounds: 4);
  await r.tester.tap(find.text(entry).last);
  await r.settle(rounds: 6);
}

int? _pickedSub(ScreenRender r) => r.container
    .read(movieDetailsProvider('movie-0'))
    ?.mediaStreams
    .defaultSubStreamIndex;

String _chip(ScreenRender r) => r.tester
    .widgetList<Text>(
      find.descendant(of: _subtitlePicker(), matching: find.byType(Text)),
    )
    .map((t) => t.data)
    .join();

void main() {
  renderScreen(
    'film subtitle picked again',
    sizes: const [ScreenSize.desktop],
    (r) async {
      final film = r.cat.byId['movie-0']!;
      final source = film.mediaSources!.first;
      final streams = [
        ...source.mediaStreams!,
        const MediaStream(
          type: MediaStreamType.subtitle,
          index: 5,
          codec: 'subrip',
          language: 'fre',
          displayTitle: 'French - SUBRIP',
          isTextSubtitleStream: true,
        ),
      ];
      r.cat.byId['movie-0'] = film.copyWith(
        mediaStreams: streams,
        mediaSources: [source.copyWith(mediaStreams: streams)],
      );

      await r.open('/details?id=movie-0');
      await r.settle();

      await _pick(r, 'French - SUBRIP');
      expect(_pickedSub(r), 5);
      expect(_chip(r), contains('French'));

      await _pick(r, 'Dutch - SUBRIP');
      expect(_pickedSub(r), 4, reason: 'a second pick replaces French');
      expect(_chip(r), contains('Dutch'));

      await _pick(r, 'English - SUBRIP');
      expect(_pickedSub(r), 3);
      expect(_chip(r), contains('English'));

      await _pick(r, 'Off');
      expect(_pickedSub(r), -1, reason: 'Off sticks too');
      expect(_chip(r), contains('Off'));
    },
  );
}
