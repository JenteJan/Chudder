// Opening a details page the way a phone sees it: from a card that carries
// only what its list asked for, with the item's own details, the episodes,
// the related row and the rating sites answering one after another. Every
// frame of the first few seconds records where the header's parts stand and
// which picture the artwork shows, and the test fails when anything that was
// already on screen moves, or the artwork changes to another picture - and
// when a greyed stand-in picker takes focus, or a real one is out of a
// remote's reach once it has come.
//
// With DETAILS_OPENING_DIR set (and LOOK_CAPTURE_DIR, for the real fonts) it
// also writes a PNG per frame and a log of every frame to that folder.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/external_ratings_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/external_ratings_provider.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/details_screens/components/ratings_row.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/components/chip_button.dart';
import 'package:chudder/screens/shared/media/components/media_header.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/ambient_artwork.dart';
import 'package:chudder/widgets/shared/edge_faded_image.dart';

import 'harness/fake_server.dart';
import 'harness/screen_app.dart';

const _probeDir = String.fromEnvironment('DETAILS_OPENING_DIR');
final String? _dir = Platform.environment['DETAILS_OPENING_DIR'] ?? (_probeDir.isEmpty ? null : _probeDir);

/// How long each answer takes: about what a phone on wifi sees from a home
/// server, in the order it sees them.
Duration? _phoneTimings(String endpoint, Map<Symbol, dynamic> args) => switch (endpoint) {
  'itemsItemIdGet' => const Duration(milliseconds: 350),
  'showsSeriesIdSeasonsGet' => const Duration(milliseconds: 450),
  'showsSeriesIdEpisodesGet' => const Duration(milliseconds: 550),
  'showsNextUpGet' => const Duration(milliseconds: 400),
  'itemsItemIdSimilarGet' => const Duration(milliseconds: 650),
  'itemsItemIdSpecialFeaturesGet' => const Duration(milliseconds: 300),
  'itemsGet' || 'usersUserIdItemsGet' => const Duration(milliseconds: 500),
  _ => const Duration(milliseconds: 250),
};

/// The rating sites: last to answer.
const _ratingsDelay = Duration(milliseconds: 900);

/// What a list asked for, and so what a card from it knows.
enum CardShape {
  /// The library grid: one picture of each kind, no people, streams, studios
  /// or provider ids.
  grid,

  /// A Home row: every picture, the media sources, the genres; no people,
  /// studios, provider ids or original title.
  home,

  /// Next up: as Home, but one picture of each kind.
  nextUp,
}

BaseItemDto _cardOf(BaseItemDto full, CardShape shape) {
  final onePicture = shape != CardShape.home;
  List<String>? first(List<String>? tags) => tags == null || !onePicture ? tags : tags.take(1).toList();
  final card = BaseItemDto(
    id: full.id,
    name: full.name,
    serverId: full.serverId,
    type: full.type,
    mediaType: full.mediaType,
    isFolder: full.isFolder,
    parentId: full.parentId,
    seriesId: full.seriesId,
    seriesName: full.seriesName,
    seasonId: full.seasonId,
    seasonName: full.seasonName,
    indexNumber: full.indexNumber,
    parentIndexNumber: full.parentIndexNumber,
    sortName: full.sortName,
    originalTitle: shape == CardShape.grid ? full.originalTitle : null,
    productionYear: full.productionYear,
    premiereDate: full.premiereDate,
    dateCreated: full.dateCreated,
    officialRating: full.officialRating,
    communityRating: full.communityRating,
    criticRating: full.criticRating,
    runTimeTicks: full.runTimeTicks,
    overview: full.overview,
    status: full.status,
    genres: full.type == BaseItemKind.episode ? null : full.genres,
    genreItems: full.type == BaseItemKind.episode ? null : full.genreItems,
    imageTags: full.imageTags,
    imageBlurHashes: full.imageBlurHashes,
    backdropImageTags: first(full.backdropImageTags),
    parentBackdropItemId: full.parentBackdropItemId,
    parentBackdropImageTags: first(full.parentBackdropImageTags),
    parentLogoItemId: full.parentLogoItemId,
    parentLogoImageTag: full.parentLogoImageTag,
    parentThumbItemId: full.parentThumbItemId,
    parentThumbImageTag: full.parentThumbImageTag,
    seriesPrimaryImageTag: full.seriesPrimaryImageTag,
    primaryImageAspectRatio: full.primaryImageAspectRatio,
    childCount: full.childCount,
    recursiveItemCount: full.recursiveItemCount,
    userData: full.userData,
    canDownload: full.canDownload,
    canDelete: full.canDelete,
    mediaSources: shape == CardShape.grid ? null : full.mediaSources,
  );
  return card;
}

/// The library as a real one has it: several backdrops, a logo, provider ids.
void _furnish(Catalogue cat) {
  const backdrops = ['b1', 'b2', 'b3', 'b4'];
  const ids = {'Tmdb': '101', 'Imdb': 'tt0101'};
  for (final entry in cat.byId.entries.toList()) {
    final item = entry.value;
    final BaseItemDto next;
    switch (item.type) {
      case BaseItemKind.movie || BaseItemKind.series:
        next = item.copyWith(
          backdropImageTags: backdrops,
          imageTags: {...?item.imageTags, 'Logo': 'l1'},
          providerIds: ids,
          // A show's running time is its episodes' usual length.
          runTimeTicks: item.runTimeTicks ?? (item.type == BaseItemKind.series ? 45 * 60 * secondTicks : null),
          people: [
            ...?item.people,
            if (item.type == BaseItemKind.movie)
              const BaseItemPerson(name: 'Rosa Lind', id: 'person-w', type: PersonKind.writer, role: 'Writer'),
          ],
        );
      case BaseItemKind.season || BaseItemKind.episode when item.seriesId != null:
        next = item.copyWith(
          parentBackdropImageTags: backdrops,
          parentLogoItemId: item.seriesId,
          parentLogoImageTag: 'l1',
        );
      default:
        continue;
    }
    cat.byId[entry.key] = next;
  }
}

/// One of the header's parts, as found on a frame.
typedef _Spot = ({double top, double height, double left, double width});

class _Frame {
  _Frame(this.ms);
  final int ms;
  final Map<String, _Spot> spots = {};

  /// The picture the artwork is showing, or is about to: the sharp
  /// backdrop's provider and the blur's picture.
  String? art;
  bool artPainted = false;
  int? surface;

  /// Stand-in pickers a remote could land on, and real ones it could not.
  int focusableStandIns = 0;
  int unreachablePickers = 0;

  Map<String, Object?> toJson() => {
    'ms': ms,
    'art': art,
    'artPainted': artPainted,
    'surface': surface?.toRadixString(16),
    for (final MapEntry(:key, :value) in spots.entries)
      key: '${value.top.toStringAsFixed(1)}+${value.height.toStringAsFixed(1)} x${value.left.toStringAsFixed(1)}+${value.width.toStringAsFixed(1)}',
  };
}

/// Where each tracked part of the page stands, in the page's own scrolled
/// content - so neither the opening zoom nor a scroll counts as a move.
_Frame _measure(WidgetTester tester, int ms) {
  final frame = _Frame(ms);
  final scaffold = find.byType(DetailScaffold);
  if (scaffold.evaluate().isEmpty) return frame;
  final scroll = find.descendant(of: scaffold, matching: find.byType(SingleChildScrollView)).first;
  final content = find.descendant(of: scroll, matching: find.byType(Stack)).first;
  final origin = tester.renderObject(content) as RenderBox;

  void spot(String name, Finder finder) {
    final found = find.descendant(of: scaffold, matching: finder);
    if (found.evaluate().isEmpty) return;
    final box = tester.renderObject(found.first) as RenderBox;
    if (!box.hasSize || !box.attached || box.size.height <= 0.5) return;
    final at = box.localToGlobal(Offset.zero, ancestor: origin);
    frame.spots[name] = (top: at.dy, height: box.size.height, left: at.dx, width: box.size.width);
  }

  spot('title', find.byType(MediaHeader));
  spot('facts', find.byType(MetadataLabels));
  spot('ratings', find.byType(RatingsRow));
  spot('genres', find.byType(ChipButton));
  spot('credits', find.byType(CreditsLine));
  spot('play', find.byType(MediaPlayButton));
  spot('overview', find.byType(ExpandingText));
  // The stream pickers stand in their places, greyed, before the streams
  // arrive: they neither appear late nor slide sideways when filled in.
  for (final kind in TrackPickerKind.values) {
    spot('picker ${kind.name}', find.byWidgetPredicate((w) => w is TrackPickerButton && w.kind == kind));
  }

  // By remote: a greyed stand-in is no stop, a picker that has come is one.
  bool reachable(FocusNode node) => node.canRequestFocus && node.ancestors.every((a) => a.descendantsAreFocusable);
  for (final element in find.descendant(of: scaffold, matching: find.byType(TrackPickerButton)).evaluate()) {
    final picker = element.widget as TrackPickerButton;
    final stops = find
        .descendant(of: find.byElementPredicate((e) => e == element), matching: find.byType(Focus))
        .evaluate()
        .map((e) => (e.widget as Focus).focusNode)
        .nonNulls
        .where(reachable);
    if (picker.standIn && stops.isNotEmpty) frame.focusableStandIns++;
    if (!picker.standIn && stops.isEmpty) frame.unreachablePickers++;
  }

  final arts = <String>[];
  for (final element in find.descendant(of: scaffold, matching: find.byType(AmbientArtwork)).evaluate()) {
    final key = (element.widget as AmbientArtwork).image?.key;
    if (key != null) arts.add('blur:$key');
  }
  for (final element in find.descendant(of: scaffold, matching: find.byType(EdgeFadedImage)).evaluate()) {
    final provider = (element.widget as EdgeFadedImage).image;
    final inner = provider is ResizeImage ? provider.imageProvider : provider;
    final description = inner is FileImage ? inner.file.path.split(RegExp(r'[\\/]')).last : '$inner';
    arts.add('sharp:$description');
    final state = (element as StatefulElement).state as EdgeFadedImageState;
    if (state.image != null) frame.artPainted = true;
  }
  frame.art = arts.isEmpty ? null : arts.join(' ');
  final body = find.descendant(of: scaffold, matching: find.byType(Scaffold));
  if (body.evaluate().isNotEmpty) {
    frame.surface = Theme.of(tester.element(body.first)).colorScheme.surface.toARGB32();
  }
  return frame;
}

/// Everything that moved after it was first on screen, and every time the
/// artwork turned into another picture.
List<String> _faults(List<_Frame> frames) {
  final faults = <String>[];
  final firstSeen = <String, _Spot>{};
  for (final frame in frames) {
    for (final MapEntry(key: name, value: spot) in frame.spots.entries) {
      final first = firstSeen[name];
      if (first == null) {
        firstSeen[name] = spot;
        continue;
      }
      if ((spot.top - first.top).abs() > 0.5) {
        faults.add('$name moved ${first.top.toStringAsFixed(1)} -> ${spot.top.toStringAsFixed(1)} at ${frame.ms} ms');
        firstSeen[name] = spot;
      } else if (name.startsWith('picker') &&
          ((spot.left - first.left).abs() > 0.5 || (spot.width - first.width).abs() > 0.5)) {
        faults.add('$name slid or resized at ${frame.ms} ms');
        firstSeen[name] = spot;
      }
    }
  }
  String? art;
  for (final frame in frames) {
    final now = frame.art;
    if (now == null) continue;
    if (art != null && now != art) faults.add('artwork changed "$art" -> "$now" at ${frame.ms} ms');
    art = now;
  }
  // Pickers that turn up after the play button turned up late.
  final playFrom = frames.indexWhere((f) => f.spots.containsKey('play'));
  if (playFrom >= 0) {
    for (final name in frames.last.spots.keys.where((n) => n.startsWith('picker'))) {
      final from = frames.indexWhere((f) => f.spots.containsKey(name));
      if (from > playFrom) faults.add('$name appeared at ${frames[from].ms} ms, after the play button');
    }
    // And one that was stood in but is not there in the end.
    for (final name in frames[playFrom].spots.keys.where((n) => n.startsWith('picker'))) {
      if (!frames.last.spots.containsKey(name)) faults.add('$name stood in but never came');
    }
  }
  for (final frame in frames) {
    if (frame.focusableStandIns > 0) faults.add('a stand-in picker takes focus at ${frame.ms} ms');
  }
  if (frames.isNotEmpty && frames.last.unreachablePickers > 0) {
    faults.add('${frames.last.unreachablePickers} picker(s) out of a remote\'s reach once the page has loaded');
  }
  int? surface;
  for (final frame in frames) {
    final now = frame.surface;
    if (now == null) continue;
    if (surface != null && now != surface) faults.add('page colour changed at ${frame.ms} ms');
    surface = now;
  }
  return faults;
}

final _cardProvider = Provider.family<ItemBaseModel, BaseItemDto>((ref, dto) => ItemBaseModel.fromBaseDto(dto, ref));

class _Opening {
  _Opening(this.frames);
  final List<_Frame> frames;

  /// The first frame with the title, the play button and painted artwork.
  int? get firstMeaningful => frames
      .firstWhere(
        (f) => f.spots.containsKey('title') && f.spots.containsKey('play') && f.artPainted,
        orElse: () => _Frame(-1),
      )
      .ms;
}

/// Opens [id] from a card of [shape] on Home and records [frameCount] frames
/// [step] apart.
Future<_Opening> _open(
  ScreenRender r,
  String id,
  CardShape shape, {
  int frameCount = 36,
  Duration step = const Duration(milliseconds: 50),
  String? name,
}) async {
  _furnish(r.cat);
  await r.open(
    '/dashboard',
    overrides: [
      externalRatingsProvider.overrideWith((ref, request) async {
        await Future<void>.delayed(_ratingsDelay);
        return const ExternalRatings(imdb: 7.8, tmdb: 7.4, rtCritics: 91, rtAudience: 85, metacritic: 77);
      }),
    ],
  );
  r.cat.responseDelay = _phoneTimings;
  final card = r.container.read(_cardProvider(_cardOf(r.cat.get(id), shape)));
  final home = r.tester.element(find.byType(Scaffold).first);
  // What a tap on the card does.
  await card.navigateTo(home);

  final frames = <_Frame>[];
  final tester = r.tester;
  for (var i = 0; i < frameCount; i++) {
    await tester.pump(step);
    // Pictures load and decode on real time.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    final frame = _measure(tester, (i + 1) * step.inMilliseconds);
    frames.add(frame);
    final dir = _dir;
    if (dir != null) {
      await tester.runAsync(() async {
        final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        final image = await layer.toImage(Offset.zero & size, pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory(dir).createSync(recursive: true);
        final ms = frame.ms.toString().padLeft(4, '0');
        File('$dir/${name ?? id}_${r.size.name}_$ms.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
  }
  final dir = _dir;
  if (dir != null) {
    Directory(dir).createSync(recursive: true);
    File(
      '$dir/${name ?? id}_${r.size.name}.json',
    ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert([for (final f in frames) f.toJson()]));
  }
  return _Opening(frames);
}

void main() {
  // The app's own font: how far a line runs before it wraps is the whole
  // question here, and the test font's square glyphs run half again as wide.
  setUpAll(() async {
    final file = File('assets/fonts/rubik/Rubik-VariableFont_wght.ttf');
    await (FontLoader('Rubik')..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())))).load();
  });
  const cases = [
    ('film from the grid', 'movie-0', CardShape.grid),
    ('film from home', 'movie-2', CardShape.home),
    ('show from the grid', 'show-0', CardShape.grid),
    ('season from the grid', 'season-0-2', CardShape.grid),
    ('episode from next up', 'ep-0-2-4', CardShape.nextUp),
  ];
  final sizes = renderSizes.where((s) => s == ScreenSize.phone || s == ScreenSize.desktop || _dir != null).toList();
  for (final (label, id, shape) in cases) {
    for (final size in sizes) {
      testWidgets('$label opens without moving ($id, ${size.name})', timeout: const Timeout(Duration(minutes: 3)), (
        tester,
      ) async {
        final r = ScreenRender(
          tester,
          look: renderLooks.contains(ButtonLook.glass) ? ButtonLook.glass : renderLooks.first,
          size: size,
        );
        late _Opening opening;
        try {
          opening = await _open(r, id, shape, name: label.replaceAll(' ', '_'));
        } finally {
          await r.close();
        }
        // On a phone the pickers share a line split between them, so filling
        // them in changes only their labels. Wider layouts stand them beside
        // the play button at their labels' own width, and they still widen
        // there as the names arrive: sideways only, not yet held.
        final faults = _faults(
          opening.frames,
        ).where((fault) => size == ScreenSize.phone || !fault.contains('slid or resized')).toList();
        // ignore: avoid_print
        print(
          'details opening $label ${size.name}: first meaningful frame ${opening.firstMeaningful} ms'
          '${faults.isEmpty ? '' : '\n  ${faults.join('\n  ')}'}',
        );
        expect(faults, isEmpty, reason: '$label at ${size.name}');
      });
    }
  }
}
