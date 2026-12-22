// What a desktop window being resized or moved costs, screen by screen.
//
// Resizing kept coming back as laggy, and each time the cause was the same
// kind of thing: a page, a banner or the navigation scaffold reading the
// window's size at the top of a big build, so that every step of the drag
// built the whole thing again - thousands of widgets a step - or a picture
// sized from the layout being decoded again at every size it passed through.
//
// Each test opens a screen in the whole app at a desktop size, then drags the
// window's corner in twenty small steps and counts the widgets built again
// and the pictures decoded. Over budget, the failure names the widgets the
// rebuilds started from and what they depend on: that is where the size is
// being read. Moving the window must build nothing at all.
//
// To see the numbers for every screen: flutter test
// test/screens_render/resize_budget_test.dart
// and look for the "resize" lines.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'harness/screen_app.dart';

/// Widgets built again on a typical step of the drag (the median), at most. A
/// screen that reads the size only where it is needed - the artwork, a grid's
/// column count, the thin wrappers round what is laid out by it - builds a
/// few dozen; a page that reads it at the top of its build builds a thousand
/// or more. On 2026-12-06 the screens here built 50 to 150 a step: the two
/// Material Scaffolds that hear all of MediaQuery and the search field's
/// floating box are most of what is left, and are the framework's.
const _rebuildsPerStep = 200;

/// A step that builds more than this is a heavy one: a layout that changes
/// in steps - a grid gaining a column, a page's margin moving on by eight
/// pixels - builds the page again on the step it changes, and no more after
/// it.
const _heavyStep = 600;

/// Heavy steps allowed in a drag. Every step heavy is a page built again in
/// full on each one - what this test is here to catch.
const _heavySteps = 3;

/// Pictures decoded again over the whole drag, at most: a decode size taken
/// from the layout goes in steps (see decodeBucket), so a drag of this length
/// crosses at most a step or two of each.
const _decodesPerDrag = 6;

/// Pictures decoded again by maximising the window and restoring it: the
/// larger size may want a step or two larger of what is on screen; the
/// restored one finds its pictures still cached.
const _decodesPerMaximise = 12;

/// What a drag of the window's corner built again.
class _Cost {
  _Cost(this.steps);

  final int steps;
  int rebuilds = 0;
  int decodes = 0;

  /// Widgets built again on each step.
  final List<int> perFrame = [];

  /// Rebuild counts by the widget each cascade started from, with what that
  /// widget depends on - the size read that has to move.
  final Map<String, int> roots = {};

  /// The typical step's rebuilds: the median, so that the odd step where the
  /// layout changes in a step of its own does not hide in an average.
  int get median {
    if (perFrame.isEmpty) return 0;
    final sorted = [...perFrame]..sort();
    return sorted[sorted.length ~/ 2];
  }

  int get heavySteps => perFrame.where((count) => count > _heavyStep).length;

  String describe() {
    final top = roots.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return '$median rebuilds a typical step, $heavySteps of $steps steps over $_heavyStep, '
        '$rebuilds in all ($perFrame), $decodes new decodes; started from:\n'
        '${top.take(8).map((e) => '  ${e.value}  ${e.key}').join('\n')}';
  }
}

/// The ancestor an element's rebuild was handed down from, if that one was
/// built again in the same frame too: render object elements are updated in
/// passing without a rebuild of their own, so they are stepped over.
Element? _builderAbove(Element element) {
  Element? found;
  element.visitAncestorElements((ancestor) {
    if (ancestor is RenderObjectElement) return true;
    found = ancestor;
    return false;
  });
  return found;
}

String _describeRoot(Element root) {
  final chain = <String>[];
  Element? at = root;
  for (var i = 0; i < 5 && at != null; i++) {
    chain.add(at.widget.runtimeType.toString());
    Element? up;
    at.visitAncestorElements((ancestor) {
      up = ancestor;
      return false;
    });
    at = up;
  }
  final aspects = <String>[];
  root.visitAncestorElements((ancestor) {
    if (ancestor is InheritedModelElement && ancestor.widget is MediaQuery) {
      // ignore: invalid_use_of_protected_member
      final depends = ancestor.getDependencies(root) as Set<Object?>?;
      if (depends != null) {
        aspects.add(
          depends.isEmpty ? 'all of MediaQuery' : 'MediaQuery $depends',
        );
      }
      return false;
    }
    return true;
  });
  return '${chain.join(' < ')}${aspects.isEmpty ? '' : '  [${aspects.join(', ')}]'}';
}

/// Runs [body] counting every widget built again, frame by frame, and which
/// widget each cascade of them started from.
Future<void> _counting(
  _Cost cost,
  Future<void> Function(void Function() endFrame) body,
) async {
  final frame = <Element>{};
  void endFrame() {
    final rootOf = <Element, Element>{};
    Element find(Element element) {
      final known = rootOf[element];
      if (known != null) return known;
      final above = _builderAbove(element);
      final root = above != null && frame.contains(above)
          ? find(above)
          : element;
      return rootOf[element] = root;
    }

    // Built and then let go in the same frame (a layout swapped for another
    // on a big jump in size): counted, but not traced, as its ancestors are
    // no longer its own.
    var letGo = 0;
    frame.removeWhere((element) {
      if (element.debugIsActive) return false;
      letGo++;
      return true;
    });
    final sizes = <Element, int>{};
    for (final element in frame) {
      final root = find(element);
      sizes[root] = (sizes[root] ?? 0) + 1;
    }
    for (final MapEntry(key: root, value: count) in sizes.entries) {
      final key = _describeRoot(root);
      cost.roots[key] = (cost.roots[key] ?? 0) + count;
    }
    cost.rebuilds += frame.length + letGo;
    cost.perFrame.add(frame.length + letGo);
    frame.clear();
  }

  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, _) {
    // Riverpod's scope rebuilds as it hands a change on; that is the
    // framework, not the screen.
    final type = element.widget.runtimeType.toString();
    if (type.contains('UncontrolledProviderScope')) return;
    frame.add(element);
  };
  try {
    await body(endFrame);
    if (frame.isNotEmpty) endFrame();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
}

int _cachedPictures() {
  final cache = PaintingBinding.instance.imageCache;
  return cache.currentSize + cache.pendingImageCount;
}

/// A window_manager event, as the desktop sends them: "move" and "resize"
/// on every step of a drag, "moved" and "resized" once it is let go.
Future<void> _windowEvent(ScreenRender r, String name) async {
  const codec = StandardMethodCodec();
  await r.tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'window_manager',
    codec.encodeMethodCall(MethodCall('onEvent', {'eventName': name})),
    (_) {},
  );
}

/// Drags the window's bottom right corner out by [steps] small steps, a
/// frame each, as a mouse does.
Future<_Cost> _dragCorner(ScreenRender r, {int steps = 20}) async {
  final cost = _Cost(steps);
  final start = r.tester.view.physicalSize;
  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = 100000;
  final picturesBefore = _cachedPictures();
  await _counting(cost, (endFrame) async {
    for (var i = 1; i <= steps; i++) {
      r.tester.view.physicalSize = start + Offset(i * 7.0, i * 3.0);
      await _windowEvent(r, 'resize');
      await r.tester.pump(const Duration(milliseconds: 16));
      endFrame();
    }
    await _windowEvent(r, 'resized');
  });
  // Decodes the drag asked for land after it.
  await r.settle(rounds: 2);
  cost.decodes = _cachedPictures() - picturesBefore;
  return cost;
}

/// Moves the window, as the desktop reports it: window_manager's "move"
/// events while it is dragged and "moved" once it is let go. The view's size
/// never changes.
Future<_Cost> _moveWindow(ScreenRender r) async {
  final cost = _Cost(1);
  await _counting(cost, (endFrame) async {
    // Frames without time passing: what a clock on the page does as time
    // goes by is not the window's doing.
    for (var i = 0; i < 20; i++) {
      await _windowEvent(r, 'move');
      await r.tester.pump();
      endFrame();
    }
    await _windowEvent(r, 'moved');
    await r.tester.pump();
  });
  return cost;
}

/// Maximises the window and restores it again: two jumps in size, a frame
/// each, as the desktop does them.
Future<_Cost> _maximiseAndRestore(ScreenRender r) async {
  final cost = _Cost(2);
  final start = r.tester.view.physicalSize;
  final picturesBefore = _cachedPictures();
  await _counting(cost, (endFrame) async {
    r.tester.view.physicalSize = Size(start.width * 1.6, start.height * 1.55);
    await _windowEvent(r, 'maximize');
    await r.tester.pump(const Duration(milliseconds: 16));
    endFrame();
    r.tester.view.physicalSize = start;
    await _windowEvent(r, 'unmaximize');
    await r.tester.pump(const Duration(milliseconds: 16));
    endFrame();
  });
  await r.settle(rounds: 2);
  cost.decodes = _cachedPictures() - picturesBefore;
  return cost;
}

/// The video's own widget: the player's picture, full size, floating or in
/// the bar.
Element? _video() {
  for (final key in const [
    Key('VideoPlayer'),
    ValueKey('floating_window_video'),
    ValueKey('mini_player_video'),
  ]) {
    final found = find.byKey(key, skipOffstage: false).evaluate();
    if (found.isNotEmpty) return found.first;
  }
  return null;
}

/// Opens a screen, drags the corner, moves the window and maximises and
/// restores it, and holds all of it to the budget. With [video], a film is on
/// screen - in the full player or floating over the screen - and its picture
/// must come through all of it as the same element: a video surface made
/// again is a texture and a controller set up again, a black flash at best.
void _budget(
  String screen,
  Future<void> Function(ScreenRender r) open, {
  bool video = false,
}) {
  renderScreen('resize $screen', sizes: const [ScreenSize.desktop], (r) async {
    await open(r);
    await r.settle(rounds: 4);
    final picture = _video();
    if (video) {
      expect(picture, isNotNull, reason: 'no video on $screen');
    }
    final drag = await _dragCorner(r);
    final move = await _moveWindow(r);
    final maximise = await _maximiseAndRestore(r);
    // ignore: avoid_print
    print(
      'resize $screen: ${drag.describe()}\nmove $screen: ${move.describe()}\n'
      'maximise $screen: ${maximise.describe()}',
    );
    if (video) {
      expect(
        identical(_video(), picture) && picture!.mounted,
        isTrue,
        reason: 'the video on $screen was made again while the window changed',
      );
    }
    expect(
      maximise.decodes,
      lessThanOrEqualTo(_decodesPerMaximise),
      reason: 'maximising $screen: ${maximise.describe()}',
    );
    expect(
      move.rebuilds,
      0,
      reason: 'moving the window over $screen: ${move.describe()}',
    );
    expect(
      drag.median,
      lessThanOrEqualTo(_rebuildsPerStep),
      reason: 'resizing $screen: ${drag.describe()}',
    );
    expect(
      drag.heavySteps,
      lessThanOrEqualTo(_heavySteps),
      reason: 'resizing $screen: ${drag.describe()}',
    );
    expect(
      drag.decodes,
      lessThanOrEqualTo(_decodesPerDrag),
      reason: 'resizing $screen: ${drag.describe()}',
    );
  });
}

/// An episode of The Night Ferry: paused in the full player, or playing in
/// the floating window ([state] minimized).
List<Override> _playing(
  ScreenRender r, {
  VideoPlayerState state = VideoPlayerState.fullScreen,
}) => [
  playBackModel.overrideWith((ref) {
    final episodes = [
      for (var e = 1; e <= 8; e++)
        ItemBaseModel.fromBaseDto(r.cat.get('ep-0-2-$e'), ref) as EpisodeModel,
    ];
    final item = episodes[2];
    return DirectPlaybackModel(
      item: item,
      media: const Media(url: 'film'),
      mediaStreams: item.mediaStreams,
      queue: episodes,
    );
  }),
  mediaPlaybackProvider.overrideWith(
    (ref) => MediaPlaybackModel(
      state: state,
      playing: state == VideoPlayerState.minimized,
      position: const Duration(minutes: 18, seconds: 24),
      duration: const Duration(minutes: 47),
      buffer: const Duration(minutes: 21),
    ),
  ),
];

void main() {
  _budget('home', (r) => r.open('/dashboard'));
  _budget('film page', (r) => r.open('/details?id=movie-0'));
  _budget('show page', (r) => r.open('/details?id=show-0'));
  _budget('person page', (r) => r.open('/details?id=person-0'));
  _budget('library grid', (r) async {
    await r.open('/dashboard');
    await r.push(
      LibrarySearchRoute(
        parentId: const ['lib-movies'],
        sortingOptions: SortingOptions.sortName,
      ),
    );
  });
  _budget('library grouped', (r) async {
    await r.open('/dashboard');
    await r.push(
      LibrarySearchRoute(
        parentId: const ['lib-movies'],
        sortingOptions: SortingOptions.sortName,
      ),
    );
    final views = find.byType(LibraryViews);
    final key = (views.evaluate().first.widget as LibraryViews).key!;
    r.container
        .read(librarySearchProvider(key).notifier)
        .setGroupBy(GroupBy.genres);
    await r.settle();
    await r.scroll(500);
  });
  _budget('library list', (r) async {
    await r.open(
      '/dashboard',
      overrides: [
        libraryViewTypeProvider.overrideWith((ref) => LibraryViewTypes.list),
      ],
    );
    await r.push(LibrarySearchRoute(parentId: const ['lib-shows']));
  });
  _budget('search', (r) => r.open('/search'));
  _budget('settings', (r) => r.open('/settings/client'));
  _budget('player', video: true, (r) async {
    await r.open('/details?id=ep-0-2-3', overrides: _playing(r));
    r.container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
    unawaited(r.router.navigatorKey.currentState!.push(VideoPlayerRoute()));
    await r.settle(rounds: 16);
  });

  // The same screens with a film playing in the floating window over them.
  List<Override> floating(ScreenRender r) =>
      _playing(r, state: VideoPlayerState.minimized);
  _budget('home, floating player', video: true, (r) {
    return r.open('/dashboard', overrides: floating(r));
  });
  _budget('film page, floating player', video: true, (r) {
    return r.open('/details?id=movie-0', overrides: floating(r));
  });
  _budget('show page, floating player', video: true, (r) {
    return r.open('/details?id=show-0', overrides: floating(r));
  });
  _budget('library grid, floating player', video: true, (r) async {
    await r.open('/dashboard', overrides: floating(r));
    await r.push(
      LibrarySearchRoute(
        parentId: const ['lib-movies'],
        sortingOptions: SortingOptions.sortName,
      ),
    );
  });
  _budget('search, floating player', video: true, (r) {
    return r.open('/search', overrides: floating(r));
  });
  _budget('settings, floating player', video: true, (r) {
    return r.open('/settings/client', overrides: floating(r));
  });

  // A dialog open over it all: the chrome above the pages - title bar, side
  // bar, floating player - is darkened through a colour filter while it
  // stands (ModalDimmed). Resizing under it must cost no more than without.
  _budget('film page, dialog over the floating player', video: true, (r) async {
    await r.open('/details?id=movie-0', overrides: floating(r));
    final page = r.tester.element(find.byType(Scaffold).first);
    unawaited(
      showTvDialog<void>(
        context: page,
        builder: (context) => const Dialog(
          child: SizedBox(width: 300, height: 160, child: Center(child: Text('A dialog'))),
        ),
      ),
    );
    await r.settle();
    expect(find.text('A dialog'), findsOneWidget);
    expect(r.container.read(modalDimProvider).value, greaterThan(0));
  });
}
