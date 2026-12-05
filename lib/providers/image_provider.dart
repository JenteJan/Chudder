import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';

const _defaultHeight = 576;
const _defaultWidth = 384;
const _defaultQuality = 90;

final imageUtilityProvider = Provider<ImageNotifier>((ref) {
  return ImageNotifier(ref: ref);
});

/// The current server's image URLs, for code that has a [Ref] at hand.
class ImageNotifier {
  final Ref ref;
  ImageNotifier({
    required this.ref,
  });

  /// The URLs for the server as it is now.
  ImageUrls get urls => ImageUrls(ServerUrlBuilder.forBase(ref.read(serverUrlProvider)));
}

/// Image URLs on one server. Holds nothing but the server's parsed address,
/// so a batch of items can make one and build every URL with it.
///
/// Every URL is empty when there is no valid server address.
class ImageUrls {
  const ImageUrls(this.server);

  final ServerUrlBuilder? server;

  String _build(List<String> pathSegments, [Map<String, String?>? queryParameters]) {
    try {
      return server?.url(pathSegments, queryParameters) ?? '';
    } catch (e) {
      return '';
    }
  }

  String user(String id) => _build(['Users', id, 'Images', ImageType.primary.value ?? 'Primary']);

  /// [tag] is the server's image tag, when known. It puts the picture's
  /// version in the URL - as the backdrop URLs below already do - so that a
  /// replaced poster or logo is a different URL to every cache between the
  /// server and the screen, instead of the same URL with new bytes behind it.
  ///
  /// [maxWidth] and [maxHeight] are a fill box: the picture is scaled until it
  /// covers both. With [bound] they are a bound instead, which the picture is
  /// scaled to fit inside - for logos, whose shape has nothing to do with the
  /// box they are drawn in. [format] asks the server to convert.
  String item(String? itemId,
      {ImageType type = ImageType.primary,
      int maxHeight = _defaultHeight,
      int maxWidth = _defaultWidth,
      int quality = _defaultQuality,
      bool bound = false,
      ImageFormat? format,
      String? tag}) {
    if (itemId == null) return "";
    return _build(
      ['Items', itemId, 'Images', type.value ?? 'Primary'],
      {
        if (bound) ...{
          'maxHeight': maxHeight.toString(),
          'maxWidth': maxWidth.toString(),
        } else ...{
          'fillHeight': maxHeight.toString(),
          'fillWidth': maxWidth.toString(),
        },
        'quality': quality.toString(),
        if (format?.value != null) 'format': format!.value!,
        if (tag != null && tag.isNotEmpty) 'tag': tag,
      },
    );
  }

  String itemOriginal(String? itemId, {ImageType type = ImageType.primary, String? tag}) {
    if (itemId == null) return "";
    return _build(
      ['Items', itemId, 'Images', type.value ?? 'Primary'],
      {if (tag != null && tag.isNotEmpty) 'tag': tag},
    );
  }

  String backdropOriginal(String itemId, int index, String hash) =>
      _build(['Items', itemId, 'Images', 'Backdrop', index.toString()], {'tag': hash});

  String backdrop(
    String itemId,
    int index,
    String hash, {
    int maxHeight = _defaultHeight,
    int maxWidth = _defaultWidth,
    int quality = _defaultQuality,
  }) =>
      _build(
        ['Items', itemId, 'Images', 'Backdrop', index.toString()],
        {
          'tag': hash,
          'fillHeight': maxHeight.toString(),
          'fillWidth': maxWidth.toString(),
          'quality': quality.toString(),
        },
      );

  String chapter(String itemId, int index,
          {int maxHeight = _defaultHeight, int maxWidth = _defaultWidth, int quality = _defaultQuality}) =>
      _build(
        ['Items', itemId, 'Images', 'Chapter', index.toString()],
        {
          'fillHeight': maxHeight.toString(),
          'fillWidth': maxWidth.toString(),
          'quality': quality.toString(),
        },
      );
}
