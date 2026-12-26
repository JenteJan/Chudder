// Playing a film opens the player page at once, as its loader, on every
// device and over a film playing on minimized: no loading card, whose barrier
// darkened the floating window. What played before is paused, and only stopped
// once what is coming is ready; left before that, it plays on minimized.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/film_collection_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/movie_detail_screen.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/video_player.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'harness/fake_server.dart';
import 'harness/screen_app.dart';

final _refProvider = Provider<Ref>((ref) => ref);

/// A model for each film asked for, handed out when the test says so.
class _Models extends PlaybackModelHelper {
  _Models({required super.ref, required this.cat});

  final Catalogue cat;

  final Map<String, Completer<PlaybackModel?>> pending = {};

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
    bool openLiveStream = true,
  }) => (pending[item!.id] = Completer<PlaybackModel?>()).future;

  void ready(String id) {
    final item = pending[id]!;
    item.complete(_model(ref, cat, id));
  }

  void fail(String id) => pending[id]!.complete(null);
}

PlaybackModel _model(Ref ref, Catalogue cat, String id) {
  final item = ItemBaseModel.fromBaseDto(cat.get(id), ref);
  return DirectPlaybackModel(
    item: item,
    media: Media(url: id),
    mediaStreams: item.streamModel ?? MediaStreamsModel(versionStreams: const []),
  );
}

/// The player: notes what it is told, plays nothing.
class _Player extends VideoPlayerNotifier {
  _Player(super.ref, this.events) {
    state = _Wrapper(ref: ref, events: events);
  }

  final List<String> events;

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,
    bool openFullScreen = false,
    void Function()? onOpened,
    bool goesOn = false,
    bool previousFinished = false,
    bool recovering = false,
  }) async {
    final old = ref.read(playBackModel);
    if (old != null) events.add('stopped ${old.item.id}');
    events.add('loaded ${model.item.id}');
    ref
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(state: VideoPlayerState.fullScreen, playing: true));
    ref.read(playBackModel.notifier).state = model;
    return true;
  }
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.events});

  final List<String> events;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) {
    final item = ref.read(playBackModel)?.item;
    if (item == null) return null;
    return ColoredBox(key: key, color: Colors.blueGrey);
  }

  @override
  Future<void> pause() async => events.add('paused ${ref.read(playBackModel)?.item.id}');

  @override
  Future<void> play() async => events.add('played ${ref.read(playBackModel)?.item.id}');
}

/// The collections, answering when the test says so.
class _Collections extends FilmCollections {
  _Collections(super.ref, this.cat);

  final Catalogue cat;
  final answer = Completer<({String id, String name})?>();
  int asked = 0;

  @override
  Future<({String id, String name})?> collectionOf(MovieModel film) {
    asked++;
    return answer.future;
  }

  @override
  Future<List<ItemBaseModel>> playableIn(String collectionId) async => [
    for (final id in ['movie-0', 'movie-4']) ItemBaseModel.fromBaseDto(cat.get(id), ref),
  ];
}

class _Scene {
  _Scene(this.r, this.models, this.events);

  final ScreenRender r;
  final _Models models;
  final List<String> events;

  ItemBaseModel film(String id) => ItemBaseModel.fromBaseDto(r.cat.get(id), r.container.read(_refProvider));

  /// Plays [id] from the details page, as its play button does.
  Future<void> play(String id) async {
    final page = r.tester.element(find.byType(MovieDetailScreen, skipOffstage: false).first);
    unawaited(film(id).play(page, page as WidgetRef));
    await r.settle(rounds: 6);
  }

  bool get opening => find.byKey(const Key('PlayerOpeningCancel')).evaluate().isNotEmpty;

  void expectNoCard() {
    expect(find.byType(LookDialog), findsNothing, reason: 'a loading card came up');
    expect(r.container.read(modalDimProvider).value, 0, reason: 'something dims the app');
  }
}

/// Opens the details page of movie-0 with the fakes in place; with
/// [minimized], movie-1 plays in the floating window (the bar on a television).
Future<_Scene> _open(ScreenRender r, {bool minimized = false, List<Override> also = const []}) async {
  final events = <String>[];
  late _Models models;
  final List<Override> overrides = [
    playbackModelHelper.overrideWith((ref) => models = _Models(ref: ref, cat: r.cat)),
    floatingVideoWindowOverrideProvider.overrideWith((ref) => true),
    ...also,
    if (minimized) ...[
      playBackModel.overrideWith((ref) => _model(ref, r.cat, 'movie-1')),
      mediaPlaybackProvider.overrideWith(
        (ref) => MediaPlaybackModel(
          state: VideoPlayerState.minimized,
          playing: true,
          position: const Duration(minutes: 18),
          duration: const Duration(minutes: 128),
        ),
      ),
    ],
  ];
  await r.open('/dashboard/details?id=movie-0', overrides: overrides, player: (ref) => _Player(ref, events));
  r.container.read(playbackModelHelper);
  await r.settle(rounds: 4);
  return _Scene(r, models, events);
}

/// Plays movie-0 from a sheet over its page, then takes the sheet away while
/// the film loads. The root navigator, and the sheet's context.
Future<(NavigatorState, BuildContext)> _playFromSheetThatGoes(ScreenRender r, _Scene s) async {
  final page = r.tester.element(find.byType(MovieDetailScreen).first);
  final navigator = Navigator.of(page, rootNavigator: true);
  late BuildContext origin;
  late WidgetRef originRef;
  final sheet = DialogRoute<void>(
    context: page,
    builder: (_) => Consumer(
      builder: (context, ref, _) {
        origin = context;
        originRef = ref;
        return const SizedBox(width: 10, height: 10);
      },
    ),
  );
  unawaited(navigator.push(sheet));
  await r.settle(rounds: 4);
  unawaited(s.film('movie-0').play(origin, originRef));
  await r.settle(rounds: 6);
  expect(s.opening, isTrue);
  navigator.removeRoute(sheet);
  await r.settle(rounds: 6);
  return (navigator, origin);
}

/// Whether the selection is on the opening's close.
bool _onCancel() {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  var found = focused.widget.key == const Key('PlayerOpeningCancel');
  focused.visitAncestorElements((element) {
    if (element.widget.key == const Key('PlayerOpeningCancel')) found = true;
    return !found;
  });
  return found;
}

void main() {
  const sizes = [ScreenSize.desktop, ScreenSize.phone, ScreenSize.tv];

  renderScreen('play_from_nothing', sizes: sizes, (r) async {
    final s = await _open(r);
    await s.play('movie-0');

    expect(find.byType(VideoPlayer), findsOneWidget, reason: 'the player page did not open at once');
    expect(s.opening, isTrue, reason: 'the page does not show the opening');
    expect(find.byType(DesktopControls), findsNothing, reason: 'controls over a film that is not there');
    s.expectNoCard();
    if (r.size.isTv) {
      // The remote starts on the close, and select on it cancels.
      expect(_onCancel(), isTrue, reason: 'the remote is not on the close');
    }

    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, ['loaded movie-0']);
    expect(s.opening, isFalse, reason: 'the opening stayed up over the film');
    expect(r.container.read(playerOpeningProvider), isNull);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.byType(DesktopControls), findsOneWidget, reason: 'no controls once the film came');
  });

  // The title in the player is the way to its page: the film goes on in the
  // small player, and a page that is already there is not opened twice.
  renderScreen('player_title_opens_page', sizes: sizes, (r) async {
    final s = await _open(r);
    // Counted, and only the last by its id: the router writes the newest
    // page's address on every page of the stack.
    List<RouteData> pages() {
      final tab = r.container.read(routerProvider)!.topMostRouter(ignorePagelessRoutes: true) as StackRouter;
      return [
        for (final page in tab.stack)
          if (page.name == DetailsRoute.name) page.routeData,
      ];
    }

    Future<void> playAndPressTitle(String id) async {
      if (s.models.pending[id]?.isCompleted ?? false) {
        // Playing on minimized: the player comes back up as it is.
        r.container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
        final page = r.tester.element(find.byType(MovieDetailScreen).first);
        unawaited(Navigator.of(page, rootNavigator: true).push(VideoPlayerRoute()));
      } else {
        await s.play(id);
        s.models.ready(id);
      }
      await r.settle(rounds: 8);
      expect(find.byType(DesktopControls), findsOneWidget);
      final title = find.byType(PlayerTitleLink);
      expect(title, findsOneWidget);
      if (r.size.isTv) return;
      await r.tester.tap(title);
      await r.settle(rounds: 10);
      expect(find.byType(VideoPlayer), findsNothing, reason: 'the player stayed over the page');
      expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.minimized);
    }

    await playAndPressTitle('movie-0');
    if (r.size.isTv) {
      // Leaving the player stops the film there: only words.
      expect(r.tester.widget<PlayerTitleLink>(find.byType(PlayerTitleLink)).onTap, isNull);
      return;
    }
    expect(pages(), hasLength(1), reason: 'its page was opened a second time');

    for (final time in ['first', 'second']) {
      await playAndPressTitle('movie-1');
      expect(pages(), hasLength(2), reason: 'the $time press');
      expect(pages().last.argsAs<DetailsRouteArgs>().id, 'movie-1');
    }

    // An episode's page is its show's, which does for the next one too.
    await playAndPressTitle('ep-0-1-1');
    final show = pages().last;
    expect(show.argsAs<DetailsRouteArgs>().id, 'show-0');
    await playAndPressTitle('ep-0-1-2');
    expect(pages().last.matchId, show.matchId, reason: 'the show was opened a second time');
  });

  // Which collection a film is in can take a request for each one there is.
  // Nobody waits for that, and it is not asked next to the film's own start.
  renderScreen('play_asks_collection_after_start', sizes: sizes, (r) async {
    late _Collections collections;
    final s = await _open(
      r,
      also: [filmCollectionsProvider.overrideWith((ref) => collections = _Collections(ref, r.cat))],
    );
    r.container.read(filmCollectionsProvider);
    await s.play('movie-0');
    expect(s.models.pending, contains('movie-0'));
    expect(collections.asked, 0, reason: 'the collections were gone through before the film was there');

    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, ['loaded movie-0']);
    expect(collections.asked, 1);
    collections.answer.complete((id: 'set', name: 'Set'));
    await r.settle(rounds: 4);
    expect(r.container.read(playbackOriginProvider)?.id, 'set');
    expect(r.container.read(playBackModel)?.queue.map((item) => item.id), ['movie-0', 'movie-4']);
  });

  renderScreen('play_waits_for_collection_languages', sizes: const [ScreenSize.tv], (r) async {
    late _Collections collections;
    final s = await _open(
      r,
      also: [filmCollectionsProvider.overrideWith((ref) => collections = _Collections(ref, r.cat))],
    );
    r.container.read(filmCollectionsProvider);
    r.container
        .read(languagePreferencesProvider.notifier)
        .remember(
          RememberedLanguages(
            userId: r.container.read(userProvider)!.id,
            scopeId: 'set',
            name: 'Set',
            kind: LanguageScopeKind.collection,
            audioLanguage: 'jpn',
            savedAt: DateTime(2026),
          ),
        );
    final page = r.tester.element(find.byType(MovieDetailScreen).first);
    unawaited(s.film('movie-0').play(page, page as WidgetRef));
    await r.tester.pump();
    await r.tester.pump();
    expect(s.opening, isTrue, reason: 'the page waits for the languages too');
    expect(s.models.pending, isEmpty, reason: 'the tracks were picked before the languages were known');

    collections.answer.complete((id: 'set', name: 'Set'));
    await r.settle(rounds: 4);
    expect(s.models.pending, contains('movie-0'));
    expect(r.container.read(playbackOriginProvider)?.id, 'set');
  });

  renderScreen('play_over_minimized', sizes: sizes, (r) async {
    final s = await _open(r, minimized: true);
    // A remote cannot drag a window: the television has the bar.
    final hadWindow = !r.size.isTv;
    expect(find.byType(FloatingVideoWindow), hadWindow ? findsOneWidget : findsNothing);
    await s.play('movie-0');

    expect(find.byType(VideoPlayer), findsOneWidget, reason: 'the player page did not take over');
    expect(s.opening, isTrue, reason: 'the page shows the film playing before, not the opening');
    expect(find.byType(DesktopControls), findsNothing, reason: 'the old film\'s controls over the opening');
    s.expectNoCard();
    expect(s.events, ['paused movie-1'], reason: 'the film before was stopped, or played on under the opening');
    expect(r.container.read(playBackModel)?.item.id, 'movie-1');

    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, ['paused movie-1', 'stopped movie-1', 'loaded movie-0']);
    expect(s.opening, isFalse);
    expect(find.byType(DesktopControls), findsOneWidget);
    if (hadWindow) expect(find.byType(FloatingVideoWindow), findsNothing);
  });

  renderScreen('play_over_minimized_cancelled', sizes: sizes, (r) async {
    final s = await _open(r, minimized: true);
    await s.play('movie-0');
    expect(s.opening, isTrue);

    // Back: Escape at a desk, the remote's select on the close on a
    // television (where the selection starts), the system's back on a phone.
    if (r.size.isTv) {
      await press(r, LogicalKeyboardKey.select);
    } else if (r.size.isDesktop) {
      await press(r, LogicalKeyboardKey.escape);
    } else {
      await r.tester.binding.handlePopRoute();
      await r.settle(rounds: 4);
    }
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the page stayed up');
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.minimized);
    expect(r.container.read(playBackModel)?.item.id, 'movie-1', reason: 'the film before is gone');
    expect(s.events, ['paused movie-1', 'played movie-1'], reason: 'the film before does not play on');

    // What it waited for comes after all: not wanted any more.
    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, ['paused movie-1', 'played movie-1'], reason: 'the cancelled film was loaded anyway');
    expect(find.byType(VideoPlayer), findsNothing);
    expect(r.container.read(playerOpeningProvider), isNull);
  });

  renderScreen('play_close_button_cancels', sizes: const [ScreenSize.desktop, ScreenSize.phone], (r) async {
    final s = await _open(r);
    await s.play('movie-0');
    await r.tester.tap(find.byKey(const Key('PlayerOpeningCancel')));
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the close left the page up');
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.disposed);
    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, isEmpty, reason: 'the cancelled film was loaded anyway');
  });

  renderScreen('play_model_fails', sizes: sizes, (r) async {
    final s = await _open(r, minimized: true);
    await s.play('movie-0');
    expect(s.opening, isTrue);

    s.models.fail('movie-0');
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the page stayed up for a film that is not coming');
    expect(find.text('There was an error finding a compatible media type'), findsOneWidget, reason: 'no snack');
    expect(r.container.read(playBackModel)?.item.id, 'movie-1');
    expect(r.container.read(mediaPlaybackProvider).state, VideoPlayerState.minimized);
    expect(s.events, ['paused movie-1', 'played movie-1'], reason: 'the film before does not play on');
    expect(r.container.read(playerOpeningProvider), isNull);
  });

  // The page play was pressed on goes while the film loads - a sheet closed,
  // a row rebuilt, a tab left. Its context and ref went with it: reading
  // either after the await threw, and the film never got to the page opened
  // for it.
  renderScreen('play_origin_gone', sizes: const [ScreenSize.desktop, ScreenSize.phone], (r) async {
    final s = await _open(r);
    final (navigator, origin) = await _playFromSheetThatGoes(r, s);
    expect(origin.mounted, isFalse, reason: 'the sheet is still there');
    expect(s.opening, isTrue, reason: 'the player page went with the sheet');

    s.models.ready('movie-0');
    await r.settle(rounds: 8);
    expect(s.events, ['loaded movie-0'], reason: 'the film did not come to the page opened for it');
    expect(s.opening, isFalse);
    expect(find.byType(DesktopControls), findsOneWidget);

    // Leaving the player runs its after-steps without the sheet.
    navigator.pop();
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing);
  });

  renderScreen('play_origin_gone_fails', sizes: const [ScreenSize.desktop, ScreenSize.phone], (r) async {
    final s = await _open(r);
    final (_, origin) = await _playFromSheetThatGoes(r, s);
    expect(origin.mounted, isFalse);

    s.models.fail('movie-0');
    await r.settle(rounds: 8);
    expect(find.byType(VideoPlayer), findsNothing, reason: 'the page stayed up for a film that is not coming');
    expect(find.text('There was an error finding a compatible media type'), findsOneWidget, reason: 'no snack');
  });

  // The loading cards left (music, photos, a playlist, a group's start) are
  // about the page: they dim it, but not a film playing on in its window.
  renderScreen('loading_card_spares_player', sizes: const [ScreenSize.desktop], (r) async {
    await _open(r, minimized: true);
    expect(find.byType(FloatingVideoWindow), findsOneWidget);
    final page = r.tester.element(find.byType(MovieDetailScreen).first);
    unawaited(
      showDialog<void>(
        context: page,
        useRootNavigator: true,
        routeSettings: ModalDim.sparesPlayer,
        builder: (_) => const Center(child: Text('card')),
      ),
    );
    await r.settle(rounds: 6);
    final dim = r.container.read(modalDimProvider);
    expect(dim.value, greaterThan(0), reason: 'the page is not dimmed');
    expect(dim.forPlayer, 0, reason: 'the floating film is dimmed');

    Navigator.of(page, rootNavigator: true).pop();
    unawaited(showDialog<void>(context: page, useRootNavigator: true, builder: (_) => const Text('other')));
    await r.settle(rounds: 6);
    expect(dim.forPlayer, greaterThan(0), reason: 'any other dialog dims the floating film with the page');
  });
}
