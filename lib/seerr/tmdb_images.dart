import 'package:chudder/models/items/images_models.dart';

/// The widths TMDB serves its pictures at, beside the original upload. Its
/// image server answers each of them for posters, backdrops, stills and logos
/// alike.
enum TmdbSize {
  w92(92),
  w154(154),
  w300(300),
  w500(500),
  w780(780),
  w1280(1280);

  const TmdbSize(this.width);

  final int width;

  /// The smallest that covers [pixels] across, or null when only the original
  /// does.
  static TmdbSize? covering(double pixels) {
    for (final size in values) {
      if (size.width >= pixels) return size;
    }
    return null;
  }
}

final _tmdbAddress = RegExp(r'^(https?://image\.tmdb\.org/t/p/)[^/]+(/.+)$');

/// [url] at [size] when it is one of TMDB's pictures, and as it was when it is
/// not. A drawing (.svg) has no sizes.
String tmdbImageAt(String url, TmdbSize size) {
  final match = _tmdbAddress.firstMatch(url);
  if (match == null || url.toLowerCase().endsWith('.svg')) return url;
  return '${match[1]}${size.name}${match[2]}';
}

extension TmdbImageData on ImageData {
  /// This picture for a place that draws it small. An original is easily a
  /// megabyte or more and 33 MB once decoded, for a card 350 wide.
  ///
  /// The size is part of the key: the disk cache goes by the key, not by the
  /// address, and would otherwise hand the page that shows it large whichever
  /// size came in first.
  ImageData tmdbAt(TmdbSize size) {
    final sized = tmdbImageAt(path, size);
    return sized == path ? this : copyWith(path: sized, key: '${key}_${size.name}');
  }
}
