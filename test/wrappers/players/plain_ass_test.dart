import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';

// The header of an SRT converted to ASS, as a TV episode's embedded track
// carries it.
const _converted = '''[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,sans-serif,71,&H00FFFFFF,&H00FFFFFF,&H000F0F0F,&H000F0F0F,0,0,0,0,100,100,0,0.00,1,2.37,1.97,2,20,20,20,0
''';

// A fansub's: speakers, signs and a font of its own.
const _styled = '''[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Main,Gandhi Sans,62,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,3,1.5,2,96,96,52,1
Style: Sign,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,8,10,10,10,1

[Fonts]
fontname: GandhiSans.ttf
''';

void main() {
  test('a converted SRT is plain, so the app draws it', () {
    expect(isPlainAssHeader(_converted), isTrue);
    expect(isPlainAssHeader(_converted.replaceAll('\n', '\r\n')), isTrue);
  });

  test('styled tracks stay with libass', () {
    expect(isPlainAssHeader(_styled), isFalse);
    expect(isPlainAssHeader(_styled.substring(0, _styled.indexOf('[Fonts]'))), isFalse, reason: 'two styles');
    const oneStyleOwnFont = '$_converted\n[Fonts]\nfontname: Own.ttf\n';
    expect(isPlainAssHeader(oneStyleOwnFont), isFalse, reason: 'a font of its own');
  });
}
