// Deinterlacing (Windows): only for a film with interlaced frames, only where
// mpv draws with Direct3D 11, and off by hand for one wrongly marked so.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/wrappers/players/mpv_deinterlace.dart';

void main() {
  test('only an interlaced film gets the filter', () {
    expect(const InterlacedFilm().filter(canFilter: true), isEmpty);
    expect(const InterlacedFilm(interlaced: true).filter(canFilter: true), mpvDeinterlaceFilter);
    expect(const InterlacedFilm(interlaced: true).filter(canFilter: false), isEmpty);
    expect(const InterlacedFilm(interlaced: true, deinterlace: false).filter(canFilter: true), isEmpty);
  });

  test('whole frames in a mixed film stay as they are', () {
    expect(mpvDeinterlaceFilter, contains('interlaced-only=yes'));
  });

  test('the server says which films are', () {
    VideoStreamModel stream(bool? interlaced) =>
        VideoStreamModel.fromMediaStream(dto.MediaStream(codec: 'mpeg2video', isInterlaced: interlaced));
    expect(stream(true).isInterlaced, isTrue);
    expect(stream(null).isInterlaced, isFalse);
  });
}
