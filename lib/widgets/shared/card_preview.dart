import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:media_kit_video/media_kit_video.dart';

import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/key_steering.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/preview_texture_size.dart';
import 'package:chudder/wrappers/players/mpv_contexts.dart';
import 'package:chudder/wrappers/players/video_texture_size.dart';

final _log = Logger('CardPreview');

/// How long a card has to stay selected before it starts playing. Long enough
/// that moving across a row does not start a stream for every card on the way.
const Duration kCardPreviewDwell = Duration(milliseconds: 900);

/// How long a preview plays before the card goes back to its artwork, until it
/// is selected again. A pointer left resting on a card streamed the whole
/// film, tens of gigabytes of a large one, to a room nobody may be in.
const Duration kCardPreviewLength = Duration(minutes: 2);

const Duration _fadeIn = Duration(milliseconds: 450);
const Duration _fadeOut = Duration(milliseconds: 250);

/// The one preview playing, if any, and the card it belongs to.
class CardPreviewSession {
  CardPreviewSession._(this.owner, this.itemId, this.controller);

  final Object owner;
  final String itemId;
  final VideoController controller;

  /// Whether the picture is moving: until then the card keeps its artwork, so
  /// the video never shows up as a black box or a frozen first frame.
  final ValueNotifier<bool> ready = ValueNotifier(false);
}

final cardPreviewProvider = Provider<CardPreviewController>((ref) {
  final controller = CardPreviewController(ref);
  ref.onDispose(controller.dispose);
  return controller;
});

/// Plays a wide card silently from where it was left off, while it is the
/// selected one.
///
/// One player for the whole app, made the first time a card asks and kept:
/// selecting another card stops what it plays and opens the next. It used to
/// be a new player per preview, disposed when the card lost the selection -
/// and disposing one that was still opening its stream took the whole app
/// down with it. Stopping and reopening is what a player is built for.
///
/// Its own player rather than the app's: the preview must not touch what the
/// player, the mini player or the OS media controls think is playing, nor
/// report progress to the server. None plays while anything else does.
class CardPreviewController {
  CardPreviewController(this.ref) {
    ref.listen(mediaPlaybackProvider.select((value) => value.state), (_, next) {
      if (next != VideoPlayerState.disposed) stopAll();
    });
    ref.listen(isVideoPlayerRouteOpenProvider, (_, next) {
      if (next) stopAll();
    });
    // A window behind a game, minimised or just not the one in use shows its
    // previews to nobody. A card under a resting pointer never hears it leave
    // when another window comes up, and kept a whole film streaming and
    // decoding in the background.
    appInUse.addListener(_onAppInUse);
  }

  void _onAppInUse() {
    if (!appInUse.value) stopAll();
  }

  /// Whether the app is the one in use. Cards listen, to start again on return.
  ValueListenable<bool> get foreground => appInUse;

  final Ref ref;

  final ValueNotifier<CardPreviewSession?> session = ValueNotifier(null);

  mpv.Player? _player;
  VideoController? _video;

  /// Only on Windows: elsewhere media_kit sizes the texture to each new film
  /// by itself.
  PreviewTextureSize? _texture;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  Timer? _frames;
  Object? _pendingOwner;
  Timer? _dwell;
  Timer? _end;
  int _generation = 0;
  bool _disposed = false;

  /// Whether [item] can be previewed at all right now.
  bool canPreview(ItemBaseModel item) {
    if (!SettingFields.cardPreviews.appliesHere || _disposed || !foreground.value) return false;
    if (item is! MovieModel && item is! EpisodeModel) return false;
    if (!ref.read(homeSettingsProvider).cardPreviews) return false;
    if (ref.read(lowMemoryProvider).uses(LowMemoryPart.cardPreviews)) return false;
    if (ref.read(offlineStateProvider)) return false;
    if (ref.read(mediaPlaybackProvider).state != VideoPlayerState.disposed) return false;
    if (ref.read(isVideoPlayerRouteOpenProvider)) return false;
    if (!_fitsConnection(item)) return false;
    return ref.read(userProvider)?.credentials.token != null;
  }

  /// Whether the connection may carry [item] as it is, which is how a preview
  /// gets it: not over mobile data, nor above the quality the settings allow
  /// playback itself on this connection.
  bool _fitsConnection(ItemBaseModel item) {
    final connection = ref.read(connectivityStatusProvider);
    if (ref.read(connectivityStatusProvider.notifier).onMobileData) return false;
    final settings = ref.read(videoPlayerSettingsProvider);
    final limit = selectPlaybackBitrate(
      homeInternet: connection.homeInternet,
      maxHomeBitrate: settings.maxHomeBitrate,
      maxInternetBitrate: settings.maxInternetBitrate,
    ).calculatedBitRate;
    // Original and automatic set none.
    if (limit <= 0) return true;
    return (item.streamModel?.videoStreams.firstOrNull?.bitRate ?? 0) <= limit;
  }

  /// [owner] is selected and shows [item]; it plays once it has stayed so.
  /// [cardSize] is how large the card is by then, in physical pixels.
  void select(Object owner, ItemBaseModel item, {Size Function()? cardSize}) {
    if (_pendingOwner == owner || session.value?.owner == owner) return;
    stopAll();
    if (!canPreview(item)) return;
    _pendingOwner = owner;
    final generation = _generation;
    _dwell = Timer(kCardPreviewDwell, () => _start(owner, item, generation, cardSize));
  }

  /// [owner] is no longer selected.
  void deselect(Object owner) {
    if (_pendingOwner == owner || session.value?.owner == owner) stopAll();
  }

  void stopAll() {
    ++_generation;
    _dwell?.cancel();
    _dwell = null;
    _end?.cancel();
    _end = null;
    _pendingOwner = null;
    if (session.value == null) return;
    session.value = null;
    // The card fades the picture out first; the player stops once it has, and
    // only if no new preview has opened on it meanwhile. A second stop within
    // the fade must not call this one off: starting a film from a previewing
    // card stops twice (the playback starting, then its route opening), and
    // the second used to cancel the first - the preview kept streaming and
    // decoding, muted and unseen, under the film.
    Future.delayed(_fadeOut + const Duration(milliseconds: 50), _letGo);
  }

  /// Stops the player, unless another preview has taken it, and lets go of
  /// what it drew into. The player itself stays: see the class.
  Future<void> _letGo() async {
    if (_disposed || session.value != null) return;
    try {
      await _player?.stop();
    } catch (_) {}
    if (_disposed || session.value != null) return;
    _texture?.stopped();
  }

  @visibleForTesting
  Future<(mpv.Player, VideoController)> ensurePlayer() async {
    final existing = _player;
    final existingVideo = _video;
    if (existing != null && existingVideo != null) return (existing, existingVideo);

    // Normally done by the app's player the first time something plays; a
    // preview can come first.
    mpv.MediaKit.ensureInitialized();
    final player = MpvContexts.create(
      const mpv.PlayerConfiguration(
        title: 'Chudder preview',
        muted: true,
        libass: false,
        bufferSize: 32 * 1024 * 1024,
        logLevel: mpv.MPVLogLevel.warn,
      ),
    );
    final hardware = ref.read(videoPlayerSettingsProvider).hardwareAccel;
    final sized = hardware && defaultTargetPlatform == TargetPlatform.windows;
    final video = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: hardware,
        width: sized ? PreviewTextureSize.released.width.toInt() : null,
        height: sized ? PreviewTextureSize.released.height.toInt() : null,
      ),
    );
    _player = player;
    _video = video;
    if (defaultTargetPlatform == TargetPlatform.windows) _drawUntilMade(video);
    if (sized) {
      final texture = _texture = PreviewTextureSize((size) => setVideoTextureSize(video, size));
      _subscriptions.add(player.stream.videoParams.listen((params) {
        final size = Size((params.dw ?? 0).toDouble(), (params.dh ?? 0).toDouble());
        texture.setSource((params.rotate ?? 0) % 180 != 0 ? size.flipped : size);
      }));
    }

    if (player.platform is mpv.NativePlayer) {
      final native = player.platform as dynamic;
      // No sound to play, so none to decode - and no audio device opened.
      await native.setProperty('aid', 'no');
      await native.setProperty('sid', 'no');
      await native.setProperty('cache', 'yes');
      await native.setProperty('cache-on-disk', 'no');
      await native.setProperty('demuxer-max-bytes', '32M');
      // Of a small file that is minutes, for a look of a few seconds.
      await native.setProperty('cache-secs', '20');
      await native.setProperty('network-timeout', '20');
    }

    // What mpv has to say about a file it cannot play is the only clue to why
    // one title previews and the next does not.
    _subscriptions
      ..add(player.stream.error.listen((error) => _log.info('Preview of ${session.value?.itemId}: $error')))
      ..add(player.stream.log.where((entry) => entry.level == 'error' || entry.level == 'fatal').listen(
          (entry) => _log.info('Preview of ${session.value?.itemId}: mpv ${entry.prefix}: ${entry.text.trim()}')))
      ..add(player.stream.completed.listen((completed) {
        if (completed && session.value?.ready.value == true) stopAll();
      }));
    return (player, video);
  }

  /// Keeps the app drawing until [video] is made, on Windows. Its texture only
  /// comes with the app's next frame, and on a page where nothing moves there
  /// was none: the first preview after a start waited for it, unseen, until
  /// something else on the page moved.
  void _drawUntilMade(VideoController video) {
    var asked = 0;
    final frames = _frames = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (++asked > 200) return timer.cancel();
      SchedulerBinding.instance.scheduleFrame();
    });
    video.platform.future.then((_) => frames.cancel(), onError: (_) => frames.cancel());
  }

  Future<void> _start(Object owner, ItemBaseModel item, int generation, Size Function()? cardSize) async {
    _dwell = null;
    if (generation != _generation || !canPreview(item)) return;
    _pendingOwner = null;

    final position = item.userData.playBackPosition;
    final started = DateTime.now();
    try {
      final (player, video) = await ensurePlayer();
      if (generation != _generation) return;

      final current = CardPreviewSession._(owner, item.id, video);
      session.value = current;
      bool stale() => generation != _generation || !identical(session.value, current);
      // Stopped while the stream was still opening: the stop may have reached
      // the player before the file did, which then played on with nobody
      // watching: [_letGo] again then.

      _texture?.open(cardSize?.call() ?? Size.zero);
      _log.info('Preview of ${item.id} (${item.name}) opening at $position');
      // On the media, not set on the player beforehand: the player clears
      // its start position as it lets go of the last file, which comes after.
      await player.open(mpv.Media(_streamUrl(item), start: position), play: true);
      if (stale()) return await _letGo();

      // Ready once this file is moving past where it started. Opening resets
      // what the player reports, so what it said about the last file does not
      // count.
      final moving = position + const Duration(milliseconds: 200);
      final deadline = started.add(const Duration(seconds: 20));
      // Nor before its texture has the card's size.
      bool unsized() => _texture != null && video.rect.value?.size == PreviewTextureSize.released;
      while (player.state.position < moving || unsized()) {
        if (DateTime.now().isAfter(deadline)) throw TimeoutException('no moving picture after 20s');
        await Future.delayed(const Duration(milliseconds: 100));
        if (stale()) return await _letGo();
      }
      current.ready.value = true;
      _end = Timer(kCardPreviewLength, stopAll);
      _log.info('Preview of ${item.id}: playing after ${DateTime.now().difference(started).inMilliseconds}ms');
    } catch (error) {
      if (generation != _generation) return;
      _log.info('Preview of ${item.id} stopped: $error');
      stopAll();
    }
  }

  String _streamUrl(ItemBaseModel item) => buildServerUrl(
        ref,
        pathSegments: ['Videos', item.id, 'stream'],
        queryParameters: {
          'Static': 'true',
          'mediaSourceId': item.id,
          ...authQueryParameters(ref.read(userProvider)?.credentials.token),
        },
      );

  void dispose() {
    stopAll();
    _disposed = true;
    appInUse.removeListener(_onAppInUse);
    _frames?.cancel();
    _texture?.dispose();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    // The app is going away with it; the player goes with the process rather
    // than being torn down while it may still be busy. Where the process
    // outlives the app's isolate, the next one shuts it down ([MpvContexts]).
  }
}

/// Whether a card is the selected one: under the pointer, or holding the focus
/// of a keyboard or remote.
///
/// Focus alone is not a selection on a touch screen. Leaving the player hands
/// the focus back to the card that was tapped, and a phone then started a
/// preview nobody had asked for.
///
/// Nor is any key press: Flutter takes every hardware key for a keyboard,
/// and a phone's volume buttons or a headset's play key turned the card the
/// focus had been handed back to into the selected one. Focus selects only
/// while the keys steer ([KeySteering], the rule every focus mark follows).
class PreviewSelection {
  PreviewSelection() {
    _steering.addListener(_update);
  }

  final ValueListenable<bool> _steering = KeySteering.listenable;

  final ValueNotifier<bool> _active = ValueNotifier(false);
  bool _hovered = false;
  bool _focused = false;

  ValueListenable<bool> get active => _active;

  set hovered(bool value) {
    _hovered = value;
    _update();
  }

  set focused(bool value) {
    _focused = value;
    _update();
  }

  void _update() => _active.value = _hovered || (_focused && _steering.value);

  void dispose() {
    _steering.removeListener(_update);
    _active.dispose();
  }
}

/// [child] - a card's artwork - with [item] playing over it while [active].
class CardPreview extends ConsumerStatefulWidget {
  const CardPreview({required this.item, required this.active, required this.child, super.key});

  final ItemBaseModel item;
  final ValueListenable<bool> active;
  final Widget child;

  @override
  ConsumerState<CardPreview> createState() => _CardPreviewState();
}

class _CardPreviewState extends ConsumerState<CardPreview> {
  final Object _owner = Object();
  late final CardPreviewController _controller = ref.read(cardPreviewProvider);

  /// The session this card is showing, kept through the fade after it ends.
  CardPreviewSession? _shown;
  bool _visible = false;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    widget.active.addListener(_onActive);
    _controller.session.addListener(_onSession);
    _controller.foreground.addListener(_onActive);
  }

  @override
  void didUpdateWidget(covariant CardPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      oldWidget.active.removeListener(_onActive);
      widget.active.addListener(_onActive);
    }
    if (oldWidget.item.id != widget.item.id) {
      _controller.deselect(_owner);
      _onActive();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page pushed over this one, or a tab left, turns tickers off. Nothing
    // there is selected any more as far as the viewer can tell.
    _enabled = TickerMode.valuesOf(context).enabled;
    _onActive();
  }

  void _onActive() {
    if (widget.active.value && _enabled && _controller.foreground.value) {
      _controller.select(_owner, widget.item, cardSize: _physicalSize);
    } else {
      _controller.deselect(_owner);
    }
  }

  Size _physicalSize() =>
      mounted ? (context.size ?? Size.zero) * MediaQuery.devicePixelRatioOf(context) : Size.zero;

  void _onSession() {
    final session = _controller.session.value;
    if (session != null && session.owner == _owner) {
      if (identical(session, _shown)) return;
      _shown?.ready.removeListener(_onReady);
      _shown = session..ready.addListener(_onReady);
      _onReady();
    } else if (_shown != null) {
      _shown!.ready.removeListener(_onReady);
      // Never seen, nothing to fade: gone at once, before its player is.
      _update(() => _visible ? _visible = false : _shown = null);
    }
  }

  void _onReady() {
    final ready = _shown?.ready.value ?? false;
    if (ready != _visible) _update(() => _visible = ready);
  }

  /// Sessions change when another card is selected, which can be in the middle
  /// of building that card; this one catches up after the frame then.
  void _update(VoidCallback change) {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _update(change));
      return;
    }
    setState(change);
  }

  @override
  void dispose() {
    widget.active.removeListener(_onActive);
    _controller.session.removeListener(_onSession);
    _controller.foreground.removeListener(_onActive);
    _shown?.ready.removeListener(_onReady);
    _controller.deselect(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    // The video goes under the artwork, and the artwork fades away. Faded in
    // from nothing, the video was never painted - and a texture nobody paints
    // is one the player renders no frame into, so it never became ready.
    return Stack(
      fit: StackFit.expand,
      children: [
        if (shown != null)
          IgnorePointer(
            child: Video(
              controller: shown.controller,
              fit: BoxFit.cover,
              fill: Colors.transparent,
              wakelock: false,
              filterQuality: FilterQuality.medium,
              subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
              controls: NoVideoControls,
            ),
          ),
        AnimatedOpacity(
          opacity: _visible ? 0 : 1,
          duration: _visible ? _fadeIn : _fadeOut,
          curve: Curves.easeOut,
          onEnd: () {
            if (!_visible && mounted) setState(() => _shown = null);
          },
          child: widget.child,
        ),
      ],
    );
  }
}
