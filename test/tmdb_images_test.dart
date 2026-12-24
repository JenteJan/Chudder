// TMDB's pictures are asked for at about the size they are drawn, under a key
// that says which.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/screens/metadata/remote_art_preview.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/seerr/tmdb_images.dart';

void main() {
  const original = 'https://image.tmdb.org/t/p/original/a.jpg';

  test('an episode still is not the original', () {
    expect(SeerrEpisode.fromJson({'id': 1, 'stillPath': '/a.jpg'}).stillUrl, 'https://image.tmdb.org/t/p/w500/a.jpg');
  });

  test('a smaller copy of a picture is cached apart from the original', () {
    final image = ImageData(path: original, key: 'tmdb_movie_1_backdrop');
    final small = image.tmdbAt(TmdbSize.w780);
    expect(small.path, 'https://image.tmdb.org/t/p/w780/a.jpg');
    expect(small.key, isNot(image.key));
    expect(small.key, isNot(image.tmdbAt(TmdbSize.w300).key));
  });

  test('a picture from anywhere else is left alone', () {
    final image = ImageData(path: 'https://server/Items/1/Images/Backdrop/0', key: 'k');
    expect(image.tmdbAt(TmdbSize.w300), same(image));
    const drawing = 'https://image.tmdb.org/t/p/original/logo.svg';
    expect(tmdbImageAt(drawing, TmdbSize.w300), drawing);
  });

  test('the metadata editor shows a picture at the size of its cell', () {
    expect(artPreviewUrl(original, 256), 'https://image.tmdb.org/t/p/w300/a.jpg');
    expect(artPreviewUrl(original, 512), 'https://image.tmdb.org/t/p/w780/a.jpg');
    // Larger than any of the sizes.
    expect(artPreviewUrl(original, 2048), original);
    expect(artPreviewUrl('https://elsewhere.example.com/a.jpg', 256), 'https://elsewhere.example.com/a.jpg');

    final server = Uri.parse(
      artPreviewUrl('https://server/Items/1/Images/Primary?tag=t&ApiKey=k', 256, onServer: true),
    );
    expect(server.path, '/Items/1/Images/Primary');
    expect(server.queryParameters, {'tag': 't', 'ApiKey': 'k', 'maxWidth': '256'});
  });
}
