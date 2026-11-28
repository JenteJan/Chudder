// A film with one audio track shows its audio picker greyed out, with no menu
// to open and no stop for the remote; with two it is a picker as before.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show CultureDto;
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';

import 'dpad/dpad_walk.dart';

class _NoCultures extends Cultures {
  @override
  List<CultureDto> build() => const [];
}

AudioStreamModel _audio(int index, String language) => AudioStreamModel(
  displayTitle: '$language 5.1',
  name: language,
  codec: 'eac3',
  isDefault: index == 1,
  isExternal: false,
  index: index,
  language: language,
  channelLayout: '5.1',
  sampleRate: 48000,
  channels: 6,
  bitRate: 640000,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

MediaStreamsModel _streams(int tracks) => MediaStreamsModel(
  versionStreams: [
    VersionStreamModel(
      name: 'Film',
      index: 0,
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: -1,
      videoStreams: const [],
      audioStreams: [for (var i = 1; i <= tracks; i++) _audio(i, i == 1 ? 'eng' : 'nld')],
      subStreams: const [],
    ),
  ],
);

Future<void> _pump(WidgetTester tester, MediaStreamsModel streams) => pumpDpad(
  tester,
  overrides: [culturesProvider.overrideWith(_NoCultures.new)],
  child: Center(
    child: SizedBox(
      width: 220,
      height: 48,
      child: TrackPickerButton(kind: TrackPickerKind.audio, streams: streams, onChanged: (_) {}),
    ),
  ),
);

void main() {
  test('one audio track is still offered, none is not', () {
    expect(TrackPickerButton.offers(TrackPickerKind.audio, _streams(1)), isTrue);
    expect(TrackPickerButton.offers(TrackPickerKind.audio, _streams(0)), isFalse);
  });

  testWidgets('one track: greyed out, no menu, no remote stop', (tester) async {
    await _pump(tester, _streams(1));
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing, reason: 'no menu to open');
    final opacity = tester.widget<Opacity>(
      find.descendant(of: find.byType(TrackPickerButton), matching: find.byType(Opacity)).first,
    );
    expect(opacity.opacity, lessThan(1));
    await tester.tap(find.byType(TrackPickerButton));
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsNothing, reason: 'tapping it opens nothing');
    final walk = await walkDpad(tester);
    expect(walk.reached.where((node) => node is! FocusScopeNode), isEmpty, reason: 'nothing for the remote to land on');
  });

  testWidgets('two tracks: a picker as before', (tester) async {
    await _pump(tester, _streams(2));
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(find.descendant(of: find.byType(TrackPickerButton), matching: find.byType(Opacity)), findsNothing);
  });
}
