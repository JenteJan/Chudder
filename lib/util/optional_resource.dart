/// Server resources an item may simply not have.
///
/// Jellyfin answers a request for one of these with 404 when the item has
/// none: a track without lyrics, a video without trickplay at that width, an
/// item without segments, intros or theme media. That 404 means "absent", not
/// "broken", so callers treat it as empty and the API client does not log it
/// as an error.
bool isOptionalResource(Uri url) {
  final segments = url.pathSegments
      .where((s) => s.isNotEmpty)
      .map((s) => s.toLowerCase())
      .toList();
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    final hasItemBefore = i >= 2;
    switch (segment) {
      // /Audio/{id}/Lyrics
      case 'lyrics' when hasItemBefore && segments[i - 2] == 'audio':
        return true;
      // /Videos/{id}/Trickplay/...
      case 'trickplay' when hasItemBefore && segments[i - 2] == 'videos':
        return true;
      // /MediaSegments/{id}
      case 'mediasegments' when i == segments.length - 2:
        return true;
      // /Items/{id}/Intros, /Items/{id}/ThemeSongs, ...
      case 'intros' || 'themesongs' || 'themevideos' || 'thememedia'
          when hasItemBefore && segments[i - 2] == 'items':
        return true;
    }
  }
  return false;
}

/// Whether a response with [statusCode] for [url] only says the optional
/// resource is absent; see [isOptionalResource].
bool isAbsentOptionalResource(int statusCode, Uri? url) =>
    statusCode == 404 && url != null && isOptionalResource(url);
