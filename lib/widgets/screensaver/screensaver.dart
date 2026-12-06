import 'dart:async';
import 'dart:math' as math;


import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/media/components/item_logo.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/screensaver/poster_maze.dart';

/// The screensaver while it is up, for tests to find.
const screensaverKey = ValueKey('screensaver');

/// Films and shows with a backdrop, in a random order, for the screensaver.
final screensaverArtProvider = FutureProvider.autoDispose<List<ItemBaseModel>>((ref) async {
  final response = await ref.read(jellyApiProvider).itemsGet(
        recursive: true,
        includeItemTypes: [BaseItemKind.movie, BaseItemKind.series],
        imageTypes: [ImageType.backdrop],
        enableImageTypes: [ImageType.backdrop, ImageType.logo],
        imageTypeLimit: 1,
        sortBy: [ItemSortBy.random],
        limit: 40,
        enableTotalRecordCount: false,
      );
  return (response.body?.items ?? []).where((item) => item.images?.backDrop?.isNotEmpty == true).toList();
});

/// Watches for a while with nothing pressed and then lays the library's
/// artwork over the whole app, drifting, with the logo wandering over it -
/// for a television left on the menus, or walks a maze walled with posters
/// ([ScreensaverStyle]). Anything pressed takes it away again,
/// and that press does nothing else.
///
/// Above everything the app draws, so no page, sheet or keyboard can sit over
/// it. How long it waits is [ScreensaverDelay], which by default only counts
/// on a television.
class ScreensaverHost extends ConsumerStatefulWidget {
  const ScreensaverHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ScreensaverHost> createState() => _ScreensaverHostState();
}

class _ScreensaverHostState extends ConsumerState<ScreensaverHost> with WidgetsBindingObserver {
  Timer? _timer;
  DateTime _lastInput = clock.now();
  bool _active = false;

  /// Fully faded in: the app under it is taken off the screen, so its glass
  /// and blur are not composited again on every frame of the drift.
  bool _covering = false;

  /// Where the selection was, to hand it back when the screensaver goes.
  FocusNode? _focusBefore;

  /// Where the mouse was when it first moved over the screensaver: a nudge
  /// is not a wake-up, a real move is.
  Offset? _hoverFrom;

  AppLifecycleState _lifecycle = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) => _arm());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.resumed) {
      // Back from somewhere else is a fresh start, not five idle minutes.
      _lastInput = clock.now();
      _arm();
    } else {
      // Not on screen, or not the window in front (a desktop app's window
      // that lost focus): nothing to draw, and nobody to draw it for.
      _timer?.cancel();
      _timer = null;
      if (_active) _dismiss();
    }
  }

  Duration? get _delay {
    final setting = ref.read(clientSettingsProvider).screensaver;
    final layout = AdaptiveLayout.maybeOf(context)?.data;
    final television =
        layout != null && (layout.inputDevice == InputDevice.dPad || layout.viewSize == ViewSize.television);
    return setting.resolve(television: television);
  }

  /// Sets the timer for the rest of the wait. It is not reset on every press:
  /// it checks, when it fires, whether there was one since.
  void _arm() {
    _timer?.cancel();
    _timer = null;
    if (!mounted || _active || _lifecycle != AppLifecycleState.resumed) return;
    final delay = _delay;
    if (delay == null) return;
    final left = delay - clock.now().difference(_lastInput);
    _timer = Timer(left.isNegative ? Duration.zero : left, _due);
  }

  void _due() {
    _timer = null;
    if (!mounted) return;
    final delay = _delay;
    if (delay == null) return;
    if (clock.now().difference(_lastInput) < delay) return _arm();
    if (!_allowed) {
      _lastInput = clock.now();
      return _arm();
    }
    _focusBefore = FocusManager.instance.primaryFocus;
    _hoverFrom = null;
    setState(() => _active = true);
  }

  bool get _allowed {
    if (_lifecycle != AppLifecycleState.resumed) return false;
    if (ref.read(userProvider) == null || ref.read(offlineStateProvider)) return false;
    // Never over a film: not one on screen, paused or not, and not one going
    // on in the mini player. Music may play on under it.
    final playback = ref.read(mediaPlaybackProvider);
    if (playback.state == VideoPlayerState.fullScreen) return false;
    final playing = ref.read(playBackModel)?.item;
    if (playback.playing && playing != null && playing is! AudioModel) return false;
    return true;
  }

  void _input() {
    _lastInput = clock.now();
    if (_active) return _dismiss();
    if (_timer == null) _arm();
  }

  void _dismiss() {
    if (!_active) return;
    _lastInput = clock.now();
    setState(() {
      _active = false;
      _covering = false;
    });
    final before = _focusBefore;
    _focusBefore = null;
    // Once the app is back on the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = before?.context;
      if (before != null && context != null && context.mounted && before.canRequestFocus) before.requestFocus();
    });
    _arm();
  }

  /// Every key counts as being there. While the screensaver is up, its own
  /// focus takes the keys (see [_ScreensaverView]); this only wakes it should
  /// something else have taken the selection meanwhile.
  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) _input();
    return false;
  }

  void _onHover(PointerHoverEvent event) {
    if (!_active) return _input();
    final from = _hoverFrom ??= event.position;
    if ((event.position - from).distance > 24) _input();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(clientSettingsProvider.select((value) => value.screensaver), (_, _) => _arm());
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _input(),
      onPointerHover: _onHover,
      onPointerSignal: (_) => _input(),
      onPointerPanZoomStart: (_) => _input(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: _covering,
            child: TickerMode(enabled: !_covering, child: widget.child),
          ),
          if (_active)
            _ScreensaverView(
              key: screensaverKey,
              onCovering: () {
                if (mounted && _active) setState(() => _covering = true);
              },
              onWake: _dismiss,
            ),
        ],
      ),
    );
  }
}

class _ScreensaverView extends ConsumerStatefulWidget {
  const _ScreensaverView({required this.onCovering, required this.onWake, super.key});

  final VoidCallback onCovering;
  final VoidCallback onWake;

  @override
  ConsumerState<_ScreensaverView> createState() => _ScreensaverViewState();
}

class _ScreensaverViewState extends ConsumerState<_ScreensaverView> with SingleTickerProviderStateMixin {
  /// How long each picture is the one on screen, and how long two cross.
  static const _hold = Duration(seconds: 10);
  static const _cross = Duration(milliseconds: 2400);

  late final AnimationController _fadeIn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  final FocusNode _focus = FocusNode(debugLabel: 'Screensaver');
  Timer? _next;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Asked for outright: autofocus only takes it where nothing has it yet,
    // and the page under it always has.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
    _fadeIn.forward().whenComplete(() {
      if (mounted) widget.onCovering();
    });
    _next = Timer.periodic(_hold, (_) {
      if (mounted) setState(() => _index++);
    });
  }

  @override
  void dispose() {
    _next?.cancel();
    _fadeIn.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = ref.watch(clientSettingsProvider.select((value) => value.screensaverStyle));
    // Its own focus, so every key - back included - lands here and wakes it,
    // and none reaches the page under it to do something there as well.
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) widget.onWake();
        return KeyEventResult.handled;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onWake,
        child: FadeTransition(
          opacity: _fadeIn,
          child: ColoredBox(
            color: Colors.black,
            child: switch (style) {
              ScreensaverStyle.drift => _driftingArt(context),
              ScreensaverStyle.posterMaze => const PosterMaze(),
            },
          ),
        ),
      ),
    );
  }

  Widget _driftingArt(BuildContext context) {
    final items = ref.watch(screensaverArtProvider).value ?? const <ItemBaseModel>[];
    final item = items.isEmpty ? null : items[_index % items.length];
    final upNext = items.length < 2 ? null : items[(_index + 1) % items.length];
    final size = MediaQuery.sizeOf(context);
    final inset = math.max(32.0, size.shortestSide * 0.05);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (item != null)
          AnimatedSwitcher(
            duration: _cross,
            child: _Drift(key: ValueKey(_index), item: item, seed: _index),
          ),
        // The next picture, loading out of sight so it is there when
        // its turn comes rather than arriving as a blur.
        if (upNext != null)
          Offstage(
            child: FladderImage(image: upNext.images!.backDrop!.first, fit: BoxFit.cover),
          ),
        // Dark under the title, so a light picture leaves it legible.
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment(0.2, -0.2),
              colors: [Color(0xB0000000), Color(0x00000000)],
            ),
          ),
        ),
        if (item != null)
          Positioned(
            left: inset,
            bottom: inset,
            child: AnimatedSwitcher(
              duration: _cross,
              child: SizedBox(
                key: ValueKey(item.id),
                width: size.width * 0.3,
                height: size.height * 0.16,
                child: ItemLogo(
                  item: item,
                  imageAlignment: Alignment.bottomLeft,
                  textStyle: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ),
          ),
        const _WanderingLogo(),
      ],
    );
  }
}

/// One backdrop, slowly pushing in and across: where it starts and which way
/// it goes differ per picture.
class _Drift extends StatefulWidget {
  const _Drift({required this.item, required this.seed, super.key});

  final ItemBaseModel item;
  final int seed;

  @override
  State<_Drift> createState() => _DriftState();
}

class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  // Long enough to still be moving through the crossfade out.
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: _ScreensaverViewState._hold + _ScreensaverViewState._cross * 2,
  )..forward();

  late final math.Random _random = math.Random(widget.seed * 7919 + widget.item.id.hashCode);
  late final Alignment _from = Alignment(_random.nextDouble() * 2 - 1, _random.nextDouble() * 2 - 1);
  late final Alignment _to = Alignment(-_from.x * 0.6, -_from.y * 0.6);
  late final bool _zoomIn = _random.nextBool();

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = FladderImage(image: widget.item.images!.backDrop!.first, fit: BoxFit.cover);
    return AnimatedBuilder(
      animation: _motion,
      child: SizedBox.expand(child: image),
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_motion.value);
        final scale = _zoomIn ? 1.06 + 0.12 * t : 1.18 - 0.12 * t;
        return Transform.scale(
          scale: scale,
          alignment: Alignment.lerp(_from, _to, t)!,
          child: child,
        );
      },
    );
  }
}

/// The app's logo and name, drifting about the screen and bouncing off its
/// edges - so nothing stays lit in one place on a screen that is left on.
class _WanderingLogo extends StatefulWidget {
  const _WanderingLogo();

  @override
  State<_WanderingLogo> createState() => _WanderingLogoState();
}

class _WanderingLogoState extends State<_WanderingLogo> with SingleTickerProviderStateMixin {
  static const double _speed = 70;

  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<Offset> _position = ValueNotifier(Offset.zero);
  final GlobalKey _logoKey = GlobalKey();
  late Offset _velocity;
  Duration _last = Duration.zero;
  Size _bounds = Size.zero;
  bool _placed = false;

  @override
  void initState() {
    super.initState();
    final random = math.Random();
    final angle = (random.nextDouble() * 0.5 + 0.25) * math.pi / 2 + random.nextInt(4) * math.pi / 2;
    _velocity = Offset(math.cos(angle), math.sin(angle)) * _speed;
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _position.dispose();
    super.dispose();
  }

  Size get _logoSize => (_logoKey.currentContext?.findRenderObject() as RenderBox?)?.size ?? Size.zero;

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    final logo = _logoSize;
    if (logo.isEmpty || _bounds.isEmpty) return;
    final maxX = math.max(0.0, _bounds.width - logo.width);
    final maxY = math.max(0.0, _bounds.height - logo.height);
    if (!_placed) {
      _placed = true;
      final random = math.Random();
      _position.value = Offset(random.nextDouble() * maxX, random.nextDouble() * maxY);
      return;
    }
    var next = _position.value + _velocity * dt.clamp(0.0, 0.1);
    var velocity = _velocity;
    if (next.dx < 0 || next.dx > maxX) {
      velocity = Offset(-velocity.dx, velocity.dy);
      next = Offset(next.dx.clamp(0.0, maxX), next.dy);
    }
    if (next.dy < 0 || next.dy > maxY) {
      velocity = Offset(velocity.dx, -velocity.dy);
      next = Offset(next.dx, next.dy.clamp(0.0, maxY));
    }
    _velocity = velocity;
    _position.value = next;
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).shortestSide * 0.08;
    return LayoutBuilder(
      builder: (context, constraints) {
        _bounds = constraints.biggest;
        return ValueListenableBuilder<Offset>(
          valueListenable: _position,
          builder: (context, position, child) => Opacity(
            opacity: _placed ? 1 : 0,
            child: Transform.translate(offset: position, child: child),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              child: Opacity(
                opacity: 0.85,
                child: Row(
                  key: _logoKey,
                  mainAxisSize: MainAxisSize.min,
                  spacing: height * 0.25,
                  children: [
                    ChudderIcon(size: height),
                    Text(
                      'Chudder',
                      style: Theme.of(context).textTheme.displaySmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: height * 0.6,
                            shadows: const [Shadow(blurRadius: 16, color: Color(0x99000000))],
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
