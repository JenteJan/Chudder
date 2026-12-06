import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/local_media/local_media_name_parser.dart';

void film(String path, String title, [int? year]) {
  test('film: $path', () {
    final parsed = parseMediaPath(path);
    expect(parsed.isEpisode, isFalse, reason: '$parsed');
    expect(parsed.title, title, reason: '$parsed');
    expect(parsed.year, year, reason: '$parsed');
  });
}

void episode(String path, String title, int? season, int episode, {int? end, int? year, String? episodeTitle}) {
  test('episode: $path', () {
    final parsed = parseMediaPath(path);
    expect(parsed.isEpisode, isTrue, reason: '$parsed');
    expect(parsed.title, title, reason: '$parsed');
    expect(parsed.season, season, reason: '$parsed');
    expect(parsed.episode, episode, reason: '$parsed');
    expect(parsed.episodeEnd, end, reason: '$parsed');
    if (year != null) expect(parsed.year, year, reason: '$parsed');
    if (episodeTitle != null) expect(parsed.episodeTitle, episodeTitle, reason: '$parsed');
  });
}

void main() {
  group('films', () {
    film('The.Matrix.1999.1080p.BluRay.x264-GROUP.mkv', 'The Matrix', 1999);
    film('The Matrix (1999).mkv', 'The Matrix', 1999);
    film('The Matrix (1999) [1080p] [BluRay] [5.1] [YTS.MX].mp4', 'The Matrix', 1999);
    film('Inception.2010.2160p.UHD.BluRay.REMUX.HDR.HEVC.TrueHD.7.1.Atmos-FGT.mkv', 'Inception', 2010);
    film('Blade.Runner.2049.2017.1080p.WEB-DL.DD5.1.H264-FGT.mkv', 'Blade Runner 2049', 2017);
    film('2001.A.Space.Odyssey.1968.REMASTERED.1080p.BluRay.x265-RARBG.mp4', '2001 A Space Odyssey', 1968);
    film('1917.2019.1080p.WEBRip.x264-RARBG.mp4', '1917', 2019);
    film('1917.mkv', '1917');
    film('Big_Buck_Bunny_1080p_h264.mov', 'Big Buck Bunny');
    film('big_buck_bunny_720p_stereo.avi', 'big buck bunny');
    film('Sintel.2010.1080p.mkv', 'Sintel', 2010);
    film('Tears.of.Steel.2012.4K.mkv', 'Tears of Steel', 2012);
    film('The.French.Connection.1971.1080p.BluRay.x264.mkv', 'The French Connection', 1971);
    film('Real.Steel.2011.720p.BluRay.x264-SPARKS.mkv', 'Real Steel', 2011);
    film('Amelie.2001.FRENCH.1080p.BluRay.x264.mkv', 'Amelie', 2001);
    film('Parasite.2019.KOREAN.1080p.BluRay.H264.AAC-VXT.mp4', 'Parasite', 2019);
    film('Movie.Title.2010.PROPER.720p.HDTV.x264.mkv', 'Movie Title', 2010);
    film('The.Lord.of.the.Rings.The.Fellowship.of.the.Ring.2001.EXTENDED.1080p.BluRay.x264.mkv',
        'The Lord of the Rings The Fellowship of the Ring', 2001);
    film('Mad Max - Fury Road (2015) 1080p BluRay x264.mkv', 'Mad Max - Fury Road', 2015);
    film('Spider-Man.Into.the.Spider-Verse.2018.1080p.WEB-DL.mkv', 'Spider-Man Into the Spider-Verse', 2018);
    film('Caminandes.Llamigos.2016.1080p.mkv', 'Caminandes Llamigos', 2016);
    film('Agent 327 Operation Barbershop.mp4', 'Agent 327 Operation Barbershop');
    film('Night.of.the.Living.Dead.1968.720p.BluRay.FLAC.x264.mkv', 'Night of the Living Dead', 1968);
    film('Metropolis 1927 Restored.mkv', 'Metropolis', 1927);
    film('Häxan (1922).mkv', 'Häxan', 1922);
    film('Wall-E.2008.DVDRip.XviD.avi', 'Wall-E', 2008);
    film('Se7en.1995.1080p.mkv', 'Se7en', 1995);
    film('Avengers.Endgame.2019.IMAX.2160p.WEB-DL.DDP5.1.Atmos.HDR.HEVC-EVO.mkv', 'Avengers Endgame', 2019);
    film('Dune Part Two 2024 1080p AMZN WEB-DL DDP5 1 Atmos H 264-FLUX.mkv', 'Dune Part Two', 2024);
    film('Oppenheimer.2023.IMAX.1080p.mkv', 'Oppenheimer', 2023);
    film('Uncut.Gems.2019.1080p.mkv', 'Uncut Gems', 2019);
    film('Movie Directors Cut.mkv', 'Movie');
    film(r'C:\Films\The Matrix (1999)\movie.mkv', 'The Matrix', 1999);
    film('/media/films/Heat (1995)/Heat.mkv', 'Heat', 1995);
    film('/media/films/Heat.1995.1080p.BluRay/heat-1080p.mkv', 'heat', 1995);
    film('/films/Alien 1979/Alien.mkv', 'Alien', 1979);
    film('Ghost in the Shell [1995].mkv', 'Ghost in the Shell', 1995);
    film('Back to the Future Part II 1989.mp4', 'Back to the Future Part II', 1989);
    film('Fast & Furious 6 (2013).mkv', 'Fast & Furious 6', 2013);
    film('The.Good.the.Bad.and.the.Ugly.1966.mkv', 'The Good the Bad and the Ugly', 1966);
    film('Elephants_Dream_1024.avi', 'Elephants Dream 1024');
    film('Coffee Run - 2020.mp4', 'Coffee Run', 2020);
  });

  group('episodes', () {
    episode('Breaking.Bad.S01E02.720p.HDTV.x264-CTU.mkv', 'Breaking Bad', 1, 2);
    episode('breaking.bad.s01e02.mkv', 'breaking bad', 1, 2);
    episode('Breaking Bad - S01E02 - Cat\'s in the Bag.mkv', 'Breaking Bad', 1, 2, episodeTitle: 'Cat\'s in the Bag');
    episode('Breaking.Bad.S01E02.Cats.in.the.Bag.720p.BluRay.x264.mkv', 'Breaking Bad', 1, 2,
        episodeTitle: 'Cats in the Bag');
    episode('breaking bad - 1x02 - Cat\'s in the Bag.avi', 'breaking bad', 1, 2);
    episode('Doctor.Who.2005.S01E01.Rose.720p.mkv', 'Doctor Who', 1, 1, year: 2005, episodeTitle: 'Rose');
    episode('The.Office.US.S02E01.The.Dundies.mkv', 'The Office US', 2, 1);
    episode('Friends.S01E01E02.720p.mkv', 'Friends', 1, 1, end: 2);
    episode('Friends.S01E01-E02.mkv', 'Friends', 1, 1, end: 2);
    episode('Friends - S01E01-02.mkv', 'Friends', 1, 1, end: 2);
    episode('Game of Thrones S08 E06.mkv', 'Game of Thrones', 8, 6);
    episode('Show.Name.Season.2.Episode.5.mkv', 'Show Name', 2, 5);
    episode('Pioneer.One.S01E03.Alone.in.the.Night.mp4', 'Pioneer One', 1, 3, episodeTitle: 'Alone in the Night');
    episode('[SubsPlease] Sousou no Frieren - 12 (1080p) [ABCD1234].mkv', 'Sousou no Frieren', null, 12);
    episode('[Erai-raws] One Piece - 1071 [1080p][Multiple Subtitle].mkv', 'One Piece', null, 1071);
    episode('Bonanza.E05.mkv', 'Bonanza', null, 5);
    episode('Severance.S02E01.Hello.Ms.Cobel.2160p.ATVP.WEB-DL.DDP5.1.DV.H.265-NTb.mkv', 'Severance', 2, 1,
        episodeTitle: 'Hello Ms Cobel');
    episode('The.Mandalorian.S03E08.1080p.DSNP.WEB-DL.DDP5.1.H.264-NTb.mkv', 'The Mandalorian', 3, 8);
    episode('the.last.of.us.s01e03.1080p.web.h264-cakes.mkv', 'the last of us', 1, 3);
    episode('Planet Earth II S01E01 Islands 2160p UHD BluRay x265.mkv', 'Planet Earth II', 1, 1);
    episode('The Beverly Hillbillies (1962) - S01E04.mkv', 'The Beverly Hillbillies', 1, 4, year: 1962);
  });

  group('folders', () {
    episode('/tv/Breaking Bad/Season 1/01 - Pilot.mkv', 'Breaking Bad', 1, 1, episodeTitle: 'Pilot');
    episode(r'D:\TV\Breaking Bad (2008)\Season 02\05.mkv', 'Breaking Bad', 2, 5, year: 2008);
    episode('/tv/Breaking Bad/Season 1/Breaking.Bad.S01E07.mkv', 'Breaking Bad', 1, 7);
    episode('/tv/Breaking Bad/S03/E10.mkv', 'Breaking Bad', 3, 10);
    episode('/tv/Breaking Bad/Specials/01 - Minisode.mkv', 'Breaking Bad', 0, 1);
    episode('/tv/Pioneer One/S01E01.mkv', 'Pioneer One', 1, 1);
    episode('/tv/Pioneer One/Season 1/Episode 4.mkv', 'Pioneer One', 1, 4);
    episode('/anime/Frieren/Season 1/[Group] Frieren - 03 [1080p].mkv', 'Frieren', 1, 3);
  });

  group('titles compare', () {
    test('punctuation, case, accents and articles do not matter', () {
      expect(normaliseTitle('The Matrix'), normaliseTitle('matrix'));
      expect(normaliseTitle('Caminandes: Llamigos'), normaliseTitle('Caminandes Llamigos'));
      expect(normaliseTitle('Häxan'), normaliseTitle('Haxan'));
      expect(normaliseTitle('Fast & Furious'), normaliseTitle('Fast and Furious'));
      expect(normaliseTitle("Cat's in the Bag"), normaliseTitle('Cats in the Bag'));
    });
  });
}
