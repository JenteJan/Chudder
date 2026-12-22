// The question about a subtitle that costs the picture, at every size, and by
// remote.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/screens/video_player/components/cast_subtitle_dialog.dart';

import 'harness/screen_app.dart';

SubStreamModel _sub(int index, String codec) => SubStreamModel(
  name: '',
  id: '$index',
  title: '',
  displayTitle: 'English',
  language: 'eng',
  codec: codec,
  isDefault: false,
  isExternal: false,
  index: index,
);

void main() {
  renderScreen('cast_subtitle_question', (r) async {
    await r.open('/settings');
    final question = CastSubtitleQuestion(
      itemId: 'film',
      subtitle: _sub(3, 'PGSSUB'),
      text: _sub(4, 'subrip'),
      losesHdr: true,
    );
    CastSubtitleAnswer? answer;
    Future<void> ask() async {
      showCastSubtitleDialog(r.tester.element(find.byType(Scaffold).last), question).then((value) => answer = value);
      await r.settle();
    }

    await ask();
    expect(find.textContaining('no HDR'), findsOneWidget);
    await r.capture('cast_subtitle_question');
    // The answer that keeps the picture is the one under the thumb.
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(answer, CastSubtitleAnswer.text);
    await ask();
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.enter);
    await r.settle();
    expect(answer, CastSubtitleAnswer.draw);
  });
}
