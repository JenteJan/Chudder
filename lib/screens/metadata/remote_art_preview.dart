import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:chudder/seerr/tmdb_images.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/fladder_image.dart';

/// Where to fetch the picture at [url] from for showing it [pixels] across:
/// the size TMDB has for that, or the server's own picture ([onServer]) scaled
/// by the server. Anything else is [url] itself.
String artPreviewUrl(String url, int pixels, {bool onServer = false}) {
  if (onServer) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return url;
    return uri.replace(queryParameters: {...uri.queryParameters, 'maxWidth': '$pixels'}).toString();
  }
  final size = TmdbSize.covering(pixels.toDouble());
  return size == null ? url : tmdbImageAt(url, size);
}

/// A picture offered while editing an item, fetched and decoded for the
/// [width] it is shown at.
///
/// These are the providers' originals - a 2000 by 3000 poster is 24 MB once
/// decoded, and a screen of the picker holds a dozen. Only what is shown is
/// smaller: the picture that is chosen is still sent by its own address.
class RemoteArtPreview extends StatelessWidget {
  const RemoteArtPreview({
    required this.url,
    required this.width,
    this.onServer = false,
    this.errorWidget,
    super.key,
  });

  final String url;
  final double width;

  /// Whether the picture is one the server holds, rather than one it found.
  final bool onServer;
  final LoadingErrorWidgetBuilder? errorWidget;

  @override
  Widget build(BuildContext context) {
    // In steps, so a window being resized does not ask again at every width.
    final pixels = decodeBucket(width * MediaQuery.devicePixelRatioOf(context));
    return CachedNetworkImage(
      imageUrl: artPreviewUrl(url, pixels, onServer: onServer),
      memCacheWidth: pixels,
      cacheManager: CustomCacheManager.instance,
      errorWidget: errorWidget,
    );
  }
}
