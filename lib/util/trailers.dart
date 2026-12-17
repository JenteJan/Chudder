import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/settings_fields.dart';

/// What trailers an item has: its own trailer files on the server, and the
/// links the metadata found (YouTube, nearly always).
class ItemTrailers {
  const ItemTrailers({this.hasLocal = false, this.remoteUrls = const []});

  final bool hasLocal;
  final List<String> remoteUrls;

  bool get isEmpty => !hasLocal && remoteUrls.isEmpty;

  static ItemTrailers fromDto(BaseItemDto dto) => ItemTrailers(
    hasLocal: (dto.localTrailerCount ?? 0) > 0,
    remoteUrls: [
      for (final trailer in dto.remoteTrailers ?? const <MediaUrl>[])
        if (trailer.url case final url? when isSafeExternalLink(url)) url.trim(),
    ],
  );
}

/// The YouTube video id in [url], for the YouTube app's own link; null for
/// anything that is not a YouTube video.
String? youTubeVideoId(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^(www\.|m\.)'), '');
  if (host == 'youtu.be') return uri.pathSegments.firstOrNull?.nullIfEmpty;
  if (host != 'youtube.com' && host != 'youtube-nocookie.com') return null;
  if (uri.pathSegments.firstOrNull == 'watch') return uri.queryParameters['v']?.nullIfEmpty;
  // /embed/<id>, /shorts/<id>, /v/<id>
  if (uri.pathSegments.length >= 2 && const {'embed', 'shorts', 'v'}.contains(uri.pathSegments.first)) {
    return uri.pathSegments[1].nullIfEmpty;
  }
  return null;
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

/// Whether trailers are offered for [item] at all: films and shows.
bool offersTrailer(ItemBaseModel item) => item is MovieModel || item is SeriesModel;

/// Whether this device can open a trailer link: in a browser everywhere but
/// on a television, where only an installed YouTube app can - and only a
/// YouTube link, then. Asked once.
final remoteTrailersOpenProvider = FutureProvider<bool>((ref) async {
  if (DeviceCan.openLinks) return true;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    // Any id: the question is whether something takes the YouTube app's own
    // links (AndroidManifest's <queries> lets the app see it).
    return await launcher.canLaunchUrl(Uri.parse('vnd.youtube:dQw4w9WgXcQ'));
  } catch (_) {
    return false;
  }
});

/// The trailer links of [info] this device can open, best first.
List<String> openableTrailerUrls(ItemTrailers info, {required bool canOpenLinks}) {
  final youTube = info.remoteUrls.where((url) => youTubeVideoId(url) != null);
  if (!DeviceCan.openLinks) return canOpenLinks ? youTube.toList() : const [];
  return [...youTube, ...info.remoteUrls.where((url) => youTubeVideoId(url) == null)];
}

/// Whether a trailer link like [url] opens here - for a trailer button that
/// has its link already (Seerr's). Rebuilds once a television has found out
/// whether it has the YouTube app.
bool trailerUrlOpensHere(WidgetRef ref, String? url) {
  if (url == null || !isSafeExternalLink(url)) return false;
  final canOpen = ref.watch(remoteTrailersOpenProvider).value ?? DeviceCan.openLinks;
  return openableTrailerUrls(ItemTrailers(remoteUrls: [url]), canOpenLinks: canOpen).isNotEmpty;
}

/// Trailers per item, as the server last said: filled for free by the full
/// item a details page fetches anyway, or asked for when a menu wants to know
/// (one small request: two fields, no images).
class TrailerLookup {
  TrailerLookup(this.ref);

  final Ref ref;
  final Map<String, ItemTrailers> _known = {};
  final Map<String, Future<ItemTrailers?>> _asking = {};

  /// Bumped by [forget]: an answer asked for before then is not kept.
  int _generation = 0;

  /// Forgets everything known: another account, or another server, has
  /// other items and other trailers.
  void forget() {
    _generation++;
    _known.clear();
    _asking.clear();
  }

  /// Kept from an item fetched whole (films and shows only).
  void remember(BaseItemDto dto) {
    final id = dto.id;
    if (id == null) return;
    if (dto.type != BaseItemKind.movie && dto.type != BaseItemKind.series) return;
    // A whole item always carries both fields; a list's item may not.
    if (dto.remoteTrailers == null && dto.localTrailerCount == null) return;
    _known[id] = ItemTrailers.fromDto(dto);
  }

  ItemTrailers? peek(String itemId) => _known[itemId];

  Future<ItemTrailers?> lookup(String itemId) {
    final known = _known[itemId];
    if (known != null) return SynchronousFuture(known);
    final asking = _asking[itemId];
    if (asking != null) return asking;
    late final Future<ItemTrailers?> ask;
    ask = _ask(itemId).whenComplete(() {
      if (identical(_asking[itemId], ask)) _asking.remove(itemId);
    });
    return _asking[itemId] = ask;
  }

  /// [itemId]'s own first trailer file, to play.
  Future<SpecialFeatureModel?> localTrailer(String itemId) async {
    try {
      final service = ref.read(jellyApiProvider);
      final response = await service.api.itemsItemIdLocalTrailersGet(userId: service.account?.id, itemId: itemId);
      return SpecialFeatureModel.specialFeaturesFromDto(response.body ?? const [], ref).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<ItemTrailers?> _ask(String itemId) async {
    final generation = _generation;
    try {
      final response = await ref
          .read(jellyApiProvider)
          .itemsGet(
            ids: [itemId],
            fields: const [ItemFields.remotetrailers, ItemFields.localtrailercount],
            enableImages: false,
            enableUserData: false,
            enableTotalRecordCount: false,
          );
      final dto = response.body?.sources.firstOrNull;
      if (dto == null) return null;
      final trailers = ItemTrailers.fromDto(dto);
      if (generation == _generation) _known[itemId] = trailers;
      return trailers;
    } catch (_) {
      return null;
    }
  }
}

final trailerLookupProvider = Provider<TrailerLookup>((ref) {
  final lookup = TrailerLookup(ref);
  ref.listen(userProvider.select((user) => (user?.id, user?.credentials.serverId)), (_, _) => lookup.forget());
  return lookup;
});

/// How [item]'s trailer would be watched here, or null when it has none this
/// device can show: its own trailer file plays in the player; a link opens in
/// the YouTube app or a browser.
Future<VoidCallback?> trailerOpener(BuildContext context, WidgetRef ref, ItemBaseModel item) async {
  if (!offersTrailer(item)) return null;
  final info = await ref.read(trailerLookupProvider).lookup(item.id);
  if (info == null || !context.mounted) return null;
  final canOpen = info.hasLocal ? true : await ref.read(remoteTrailersOpenProvider.future);
  if (!context.mounted) return null;
  return _openerFor(context, ref, item.id, info, canOpenLinks: canOpen);
}

/// [trailerOpener]'s answer when it is in hand already - the item's page
/// fetched it whole - so a menu can draw the entry in its first frame.
/// `known` false: it still has to be asked.
({bool known, VoidCallback? open}) trailerOpenerNow(BuildContext context, WidgetRef ref, ItemBaseModel item) {
  if (!offersTrailer(item)) return (known: true, open: null);
  final info = ref.read(trailerLookupProvider).peek(item.id);
  if (info == null) return (known: false, open: null);
  final canOpen = info.hasLocal ? true : ref.read(remoteTrailersOpenProvider).value;
  if (canOpen == null) return (known: false, open: null);
  return (known: true, open: _openerFor(context, ref, item.id, info, canOpenLinks: canOpen));
}

VoidCallback? _openerFor(
  BuildContext context,
  WidgetRef ref,
  String itemId,
  ItemTrailers info, {
  required bool canOpenLinks,
}) {
  if (info.hasLocal) return () => playLocalTrailer(context, ref, itemId);
  final urls = openableTrailerUrls(info, canOpenLinks: canOpenLinks);
  if (urls.isEmpty) return null;
  return () => openTrailerUrl(context, urls.first);
}

/// Plays [itemId]'s own trailer file in the player.
Future<void> playLocalTrailer(BuildContext context, WidgetRef ref, String itemId) async {
  final trailer = await ref.read(trailerLookupProvider).localTrailer(itemId);
  if (trailer == null || !context.mounted) return;
  await trailer.play(context, ref, startPosition: Duration.zero);
}

/// Opens a trailer link the way this device opens one best: the YouTube app
/// where it is installed (a phone, a television), a browser tab on the web, the
/// browser on a computer. Every trailer button goes through here.
Future<void> openTrailerUrl(BuildContext context, String url) async {
  if (!isSafeExternalLink(url)) return;
  final videoId = youTubeVideoId(url);
  if (kIsWeb) {
    await launcher.launchUrl(Uri.parse(url.trim()), webOnlyWindowName: '_blank');
    return;
  }
  final mobile = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  if (mobile && videoId != null) {
    // The YouTube app, when there is one: a television's takes its own
    // scheme, a phone's the web link as well.
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (await launcher.launchUrl(
          Uri.parse('vnd.youtube:$videoId'),
          mode: launcher.LaunchMode.externalNonBrowserApplication,
        )) {
          return;
        }
      } catch (_) {}
    }
    try {
      if (await launcher.launchUrl(Uri.parse(url.trim()), mode: launcher.LaunchMode.externalNonBrowserApplication)) {
        return;
      }
    } catch (_) {}
  }
  // No browser on a television to fall back to.
  if (!DeviceCan.openLinks || !context.mounted) return;
  await launchUrl(context, url);
}
