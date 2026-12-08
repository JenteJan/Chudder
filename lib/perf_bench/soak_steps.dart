part of 'bench_steps.dart';

/// The steps a long-session soak (chudder-lab/tools/soak) is made of, on top
/// of the load-time ones: playing, the player's own controls, settings pages,
/// menus, and the window being resized. Each goes through what the app does
/// when a person does it - [ItemBaseModelExtensions.play], the player's
/// track and next-item commands, the item menu every card opens - with no
/// input injected into Windows.
extension _SoakSteps on BenchStepRunner {
  Future<PreparedStep?> prepareSoak(Map<String, dynamic> step) async {
    switch (step['action'] as String) {
      case 'discover':
        return PreparedStep(_discover);

      case 'play_item':
        final id = step['id'] as String;
        final response = await ref
            .read(jellyApiProvider)
            .usersUserIdItemsItemIdGet(itemId: id);
        final item = response.body;
        if (item == null) {
          return PreparedStep.failed(
            'item $id not found (${response.statusCode})',
          );
        }
        return PreparedStep(() async {
          final context = _topContext;
          if (context == null) return Performed(error: 'no navigator');
          final waiting = _waitForPlayback(differentFrom: null);
          unawaited(item.play(context, ref));
          return waiting;
        });

      case 'player_seek':
        return PreparedStep(() async {
          final playback = ref.read(mediaPlaybackProvider);
          if (playback.duration <= Duration.zero) {
            return Performed(error: 'nothing playing');
          }
          final fraction = (step['fraction'] as num?)?.toDouble() ?? 0.5;
          await ref
              .read(videoPlayerProvider)
              .seek(playback.duration * fraction);
          await Future<void>.delayed(
            Duration(milliseconds: (step['hold_ms'] as num?)?.toInt() ?? 1500),
          );
          return Performed();
        });

      case 'player_tracks':
        // Every subtitle track and every audio track in turn, as the
        // player's options sheet picks them, then back to the first of each.
        return PreparedStep(() async {
          final model = ref.read(playBackModel);
          if (model == null) return Performed(error: 'nothing playing');
          final player = ref.read(videoPlayerProvider);
          final hold = Duration(
            milliseconds: (step['hold_ms'] as num?)?.toInt() ?? 1200,
          );
          final limit = (step['limit'] as num?)?.toInt() ?? 3;
          final subs = (model.subStreams ?? const []).take(limit + 1).toList();
          final audio = (model.audioStreams ?? const [])
              .where((a) => a.index >= 0)
              .take(limit)
              .toList();
          for (final sub in [...subs.skip(1), ...subs.take(1)]) {
            player.swapSubtitleTrack(sub.index);
            await Future<void>.delayed(hold);
          }
          for (final track in [...audio.skip(1), ...audio.take(1)]) {
            player.swapAudioTrack(track.index);
            await Future<void>.delayed(hold);
          }
          return Performed(
            extra: {
              'subtitle_tracks': subs.length - 1,
              'audio_tracks': audio.length,
            },
          );
        });

      case 'open_player':
        // What the floating window's expand button does.
        return PreparedStep(() async {
          final context = _topContext;
          if (context == null) return Performed(error: 'no navigator');
          ref
              .read(mediaPlaybackProvider.notifier)
              .update(
                (state) => state.copyWith(state: VideoPlayerState.fullScreen),
              );
          unawaited(ref.read(videoPlayerProvider.notifier).openPlayer(context));
          return Performed(condition: _expectRoute(step));
        });

      case 'next_episode':
        return PreparedStep(() async {
          final current = ref.read(playBackModel)?.item.id;
          if (ref.read(playBackModel)?.nextVideo == null) {
            return Performed(error: 'nothing follows');
          }
          final waiting = _waitForPlayback(differentFrom: current);
          unawaited(ref.read(videoPlayerProvider).loadNextVideo());
          return waiting;
        });

      case 'settings_page':
        final route = switch (step['page']) {
          'client' => const ClientSettingsRoute(),
          'player' => const PlayerSettingsRoute(),
          'profile' => const ProfileSettingsRoute(),
          'about' => const AboutSettingsRoute(),
          _ => null,
        };
        if (route == null) {
          return PreparedStep.failed('unknown settings page ${step['page']}');
        }
        return PreparedStep(() async {
          final router = root;
          if (router == null) return Performed(error: 'no router');
          final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
          if (tabs?.activeIndex != HomeTabs.settings.index) {
            showHomeTab(router, HomeTabs.settings);
          }
          // The settings tab's page holds its pages in a tabs router of its
          // own; the list's tiles navigate it.
          await Future<void>.delayed(const Duration(milliseconds: 50));
          final settings = router
              .innerRouterOf<TabsRouter>(HomeRoute.name)
              ?.stackRouterOfIndex(HomeTabs.settings.index)
              ?.innerRouterOf<TabsRouter>(SettingsRoute.name);
          if (settings == null) return Performed(error: 'no settings router');
          unawaited(settings.navigate(route));
          return Performed();
        });

      case 'item_menu':
        final id = step['id'] as String;
        final response = await ref
            .read(jellyApiProvider)
            .usersUserIdItemsItemIdGet(itemId: id);
        final item = response.body;
        if (item == null) {
          return PreparedStep.failed(
            'item $id not found (${response.statusCode})',
          );
        }
        return PreparedStep(() async {
          final context = _topContext;
          if (context == null) return Performed(error: 'no navigator');
          unawaited(showItemActionsSheet(context, ref, item));
          return Performed();
        });

      case 'dismiss':
        // Back on whatever floats over the page: an anchored popover, then a
        // sheet, menu or dialog on any navigator.
        return PreparedStep(() async {
          if (closeTopAnchoredPopover()) {
            return Performed(extra: {'closed': 'popover'});
          }
          for (final navigator in _navigators().reversed) {
            Route<dynamic>? top;
            navigator.popUntil((route) {
              top = route;
              return true;
            });
            if (top is PopupRoute) {
              navigator.pop();
              return Performed(extra: {'closed': top.runtimeType.toString()});
            }
          }
          return Performed(extra: {'closed': null});
        });

      case 'unfocus':
        // A click elsewhere: the focused field lets go, and its suggestions
        // close.
        return PreparedStep(() async {
          FocusManager.instance.primaryFocus?.unfocus();
          return Performed();
        });

      case 'resize_sweep':
        return PreparedStep(() => _resizeSweep(step));

      case 'forget_history':
        // Drops the bench's own record of frames and requests from before
        // this step, so hours of it do not show up as the app's growth.
        return PreparedStep(() async {
          final now = Timeline.now;
          bench.binding.forgetFramesBefore(now - 5000000);
          bench.http.forgetBefore(now - 5000000);
          return Performed();
        });
    }
    return null;
  }

  List<NavigatorState> _navigators() => [
    for (final element in _findElements(
      (e) => e is StatefulElement && e.state is NavigatorState,
    ))
      (element as StatefulElement).state as NavigatorState,
  ];

  /// What the soak plays and opens, found on the server the profile is
  /// signed in to: films, shows with their seasons and episodes, people and
  /// libraries.
  Future<Performed> _discover() async {
    final api = ref.read(jellyApiProvider);
    Future<List<ItemBaseModel>> items(
      BaseItemKind kind, {
      int limit = 40,
      String? parentId,
    }) async =>
        (await api.itemsGet(
          includeItemTypes: [kind],
          recursive: true,
          parentId: parentId,
          limit: limit,
          sortBy: [ItemSortBy.sortname],
        )).body?.items ??
        const [];
    Map<String, String> named(ItemBaseModel item) => {
      'id': item.id,
      'name': item.name,
    };
    final films = await items(BaseItemKind.movie);
    final shows = await items(BaseItemKind.series, limit: 20);
    final seasons = await items(BaseItemKind.season, limit: 30);
    final episodes = await items(BaseItemKind.episode, limit: 60);
    final people =
        (await api.personsGet(limit: 30)).body ?? const <ItemBaseModel>[];
    final views = (await api.usersUserIdViewsGet()).body?.items ?? const [];
    return Performed(
      extra: {
        'films': films.map(named).toList(),
        'shows': shows.map(named).toList(),
        'seasons': seasons.map(named).toList(),
        'episodes': [
          for (final e in episodes)
            {
              ...named(e),
              if (e is EpisodeModel) 'series': e.parentId,
              if (e is EpisodeModel) 'season': e.season,
            },
        ],
        'people': people.map(named).toList(),
        'libraries': [
          for (final v in views)
            {'id': v.id, 'name': v.name, 'type': v.collectionType?.value},
        ],
      },
    );
  }

  /// Ready when the player plays and its position moves on at the pace of
  /// the clock for a second - the item other than [differentFrom], if given.
  Future<Performed> _waitForPlayback({required String? differentFrom}) async {
    final player = ref.read(videoPlayerProvider);
    final startUs = Timeline.now;
    int? readyUs;
    Duration? last;
    int? lastUs;
    var advanced = Duration.zero;
    final done = Completer<void>();
    final subscription = player.stateStream.listen((state) {
      final now = Timeline.now;
      final itemId = ref.read(playBackModel)?.item.id;
      if (!state.playing ||
          (differentFrom != null && itemId == differentFrom)) {
        lastUs = null;
        return;
      }
      final previous = last;
      final previousUs = lastUs;
      last = state.position;
      lastUs = now;
      if (previous == null || previousUs == null) return;
      final moved = state.position - previous;
      if (moved <= Duration.zero ||
          moved >
              Duration(microseconds: now - previousUs) * 2 +
                  const Duration(milliseconds: 250)) {
        return;
      }
      readyUs ??= now;
      advanced += moved;
      if (advanced >= const Duration(seconds: 1) && !done.isCompleted) {
        done.complete();
      }
    });
    await done.future.timeout(bench.config.stepTimeout, onTimeout: () {});
    await subscription.cancel();
    return Performed(
      readyUs: readyUs,
      detectedUs: Timeline.now,
      extra: {
        'wait_ms': (Timeline.now - startUs) / 1000,
        'item': ref.read(playBackModel)?.item.name,
      },
    );
  }

  /// Resizes the app's own window through [widths] (logical), one size at a
  /// time, the way a drag does: each size once its frame is drawn. Per size:
  /// how long until the first frame at it was on screen, the engine's build
  /// and raster times of every frame it took, and - with `count_builds` -
  /// how many widgets were built and render objects laid out for it.
  Future<Performed> _resizeSweep(Map<String, dynamic> step) async {
    final widths = (step['widths'] as List)
        .cast<num>()
        .map((w) => w.toDouble())
        .toList();
    final height =
        (step['height'] as num?)?.toDouble() ?? bench.config.windowHeight;
    final countBuilds = step['count_builds'] == true;
    final settle = Duration(
      milliseconds: (step['settle_ms'] as num?)?.toInt() ?? 120,
    );
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final binding = bench.binding;
    final rows = <Map<String, Object?>>[];
    final buildTotals = <String, int>{};
    final layoutTotals = <String, int>{};
    if (countBuilds) {
      debugProfileBuildsEnabled = true;
      debugProfileLayoutsEnabled = true;
      FlutterTimeline.debugCollectionEnabled = true;
    }
    try {
      for (final width in widths) {
        if (countBuilds) FlutterTimeline.debugReset();
        final dpr = view.devicePixelRatio;
        final fromUs = Timeline.now;
        // The hidden title bar leaves frame at the sides and the bottom (see
        // PerfBench.setUpWindow).
        await windowManager.setSize(Size(width + 16 / dpr, height + 8 / dpr));
        final calledUs = Timeline.now;
        // Until a frame at the new size is drawn, and then nothing more for
        // [settle]: everything the new size set off.
        final deadline = fromUs + 4000000;
        int? sizedUs;
        while (Timeline.now < deadline) {
          await Future<void>.delayed(const Duration(milliseconds: 8));
          final size = view.physicalSize / view.devicePixelRatio;
          if (sizedUs == null && (size.width - width).abs() < 1.5) {
            sizedUs = Timeline.now;
          }
          if (sizedUs == null) continue;
          final last = binding.frames.isEmpty ? null : binding.frames.last;
          final quietSince = last == null || last.beginUs < fromUs
              ? sizedUs
              : (last.endUs ?? Timeline.now);
          if (Timeline.now - quietSince >= settle.inMicroseconds &&
              binding.transientCallbackCount == 0) {
            break;
          }
          if (Timeline.now - quietSince >= settle.inMicroseconds * 4) break;
        }
        // Timings arrive in batches, after the frame.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        final frames = binding.frames
            .where((f) => f.beginUs >= fromUs)
            .toList();
        final first = frames.where((f) => f.rasterFinishUs != null).firstOrNull;
        final row = <String, Object?>{
          'width': width,
          'call_ms': (calledUs - fromUs) / 1000,
          'first_frame_ms': first == null
              ? null
              : (first.rasterFinishUs! - fromUs) / 1000,
          'frames': frames.length,
          'build_ms': [
            for (final f in frames)
              if (f.buildUs != null) f.buildUs! / 1000,
          ],
          'raster_ms': [
            for (final f in frames)
              if (f.rasterUs != null) f.rasterUs! / 1000,
          ],
          'timed_out': sizedUs == null,
        };
        if (countBuilds) {
          var builds = 0;
          var layouts = 0;
          for (final block in FlutterTimeline.debugCollect().aggregatedBlocks) {
            final name = block.name;
            if (name == 'BUILD' ||
                name == 'LAYOUT' ||
                name == 'PAINT' ||
                name == 'FINALIZE TREE' ||
                name.startsWith('Animate')) {
              continue;
            }
            if (name.startsWith('Render') || name.startsWith('_Render')) {
              layouts += block.count;
              layoutTotals[name] = (layoutTotals[name] ?? 0) + block.count;
            } else {
              builds += block.count;
              buildTotals[name] = (buildTotals[name] ?? 0) + block.count;
            }
          }
          row['builds'] = builds;
          row['layouts'] = layouts;
        }
        rows.add(row);
      }
    } finally {
      if (countBuilds) {
        debugProfileBuildsEnabled = false;
        debugProfileLayoutsEnabled = false;
        FlutterTimeline.debugCollectionEnabled = false;
      }
    }
    List<Map<String, Object>> top(Map<String, int> totals) {
      final sorted = totals.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return [
        for (final e in sorted.take(40)) {'name': e.key, 'count': e.value},
      ];
    }

    return Performed(
      extra: {
        'steps': rows,
        if (countBuilds) 'top_builds': top(buildTotals),
        if (countBuilds) 'top_layouts': top(layoutTotals),
      },
    );
  }
}
