// In a browser the subtitles' font is not among the ones loaded before the
// first frame: the page takes it off the engine's list, and the app fetches it
// when it is first needed.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/util/subtitle_font.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<double> widthOf(String text, String family) async {
    final painter = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontFamily: family, fontSize: 40)),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    return painter.width;
  }

  test('the font is in the app under the name the subtitles ask for, and loads', () async {
    expect(const SubtitleSettingsModel().style.fontFamily, subtitleFontFamily);
    final before = await widthOf('Iiii', subtitleFontFamily);
    await loadSubtitleFont(browser: true);
    expect(await widthOf('Iiii', subtitleFontFamily), isNot(before));
  });

  test('the page leaves out that font and no other', () async {
    final page = File('web/index.html').readAsStringSync();
    expect(page, contains("font.family !== '$subtitleFontFamily'"));

    // The name is the one on the engine's list.
    final list = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    expect(list.map((font) => (font as Map)['family']), contains(subtitleFontFamily));
  });
}
