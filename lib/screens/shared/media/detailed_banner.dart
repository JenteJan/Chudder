import 'dart:async';
import 'dart:ui' show ImageFilter, lerpDouble;
import 'package:flutter/foundation.dart' show ValueListenable;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/components/page_dots.dart';
import 'package:chudder/screens/shared/media/components/wide_card_art.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ambient_artwork.dart';
import 'package:chudder/widgets/shared/card_preview.dart';
import 'package:chudder/widgets/shared/edge_safe_shader_mask.dart';
import 'package:chudder/screens/shared/media/banner_backdrop.dart';
import 'package:chudder/screens/shared/media/banner_text_backing.dart';
import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

/// How long the banner stays on one item before moving on to the next.
const Duration kDetailedBannerInterval = Duration(seconds: 8);

/// How many of its items the banner rotates through. The row under it has
/// them all; the header only has to show what is there.
const int _rotationLimit = 10;

const Duration _crossfade = Duration(milliseconds: 600);

/// The banner narrower than this stands its picture over its words rather
/// than beside them.
const double _stackedBelow = 720;

/// What [HorizontalList] puts around a row's cards - its name, the gaps - and
/// what the banner puts around the row: the dots above it, the space under.
const double _rowChrome = 36 + 8 + _dotsHeight + 16;

/// The line the dots stand on between the hero and the row: their padding
/// and their own.
const double _dotsHeight = 31;

class DetailedBanner extends ConsumerStatefulWidget {
  final List<ItemBaseModel> posters;
  final Function(ItemBaseModel selected) onSelect;

  /// The name of the row of [posters].
  final String label;

  const DetailedBanner({
    required this.posters,
    required this.onSelect,
    required this.label,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DetailedBannerState();
}

/// Where everything in the banner goes, for the room there is.
///
/// The banner used to be a fixed share of the screen's height with the picture
/// pinned to its top and the words to its bottom. That is right for exactly one
/// shape of window: on anything taller than it is wide the picture ended a
/// long way above the words, with the page's bare colour in between and the
/// fade that is there to set the words off fading into nothing at all.
///
/// So the height is an outcome now, not a given. The picture is sized from the
/// width, the words are put against the picture's faded edge, and the banner is
/// as tall as that comes to.
@immutable
class _BannerGeometry {
  const _BannerGeometry({
    required this.stacked,
    required this.pictureWidth,
    required this.pictureHeight,
    required this.pictureTop,
    required this.heroHeight,
    required this.headerTop,
    required this.headerWidth,
    required this.logoHeight,
    required this.arrowCentre,
    required this.backArrowLeft,
    required this.backArrowRight,
  });

  /// The picture across the top with the words centred under it - a phone, a
  /// narrow window - rather than the picture to the right of the words.
  final bool stacked;

  final double pictureWidth;

  /// The most the picture's box stands; beside the words it also stops at the
  /// banner's own bottom edge.
  final double pictureHeight;

  /// Above the banner's own top where the page has a bar lying over it.
  final double pictureTop;

  /// The part of the banner over the dots and the row: the picture to look at,
  /// and the words.
  final double heroHeight;

  /// Where in the hero the words may begin. They stand on its bottom edge and
  /// take what they need, the summary giving way first.
  final double headerTop;

  final double headerWidth;

  final double logoHeight;

  /// The arrows' height in the hero, and where the one that goes back stands.
  /// Over the words' heads the two are at the picture's two ends, as a row's
  /// are. Beside the words the left end is where the words are, so they stand
  /// together at the right one.
  final double arrowCentre;
  final double? backArrowLeft;
  final double? backArrowRight;

  factory _BannerGeometry.of({
    required double width,
    required Size screen,
    required double topPadding,
    required bool underAppBar,
    required double rowBlock,
    required double textScale,
  }) {
    final summaryLine = 14 * 1.45 * textScale;
    // Narrow, or taller than it is wide: beside the words, a picture that has
    // to fit across such a window is a small one, with the words all over it.
    if (width < _stackedBelow || width < screen.height * 0.9) {
      // Squarer the narrower it gets: a 16:9 strip across a phone is a
      // letterbox, and the same picture cropped towards square is a poster.
      final shape = lerpDouble(1.05, 16 / 9, ((width - 360) / (_stackedBelow - 360)).clamp(0.0, 1.0))!;
      // The bar over the page is see-through; the picture runs up under it.
      final bleed = underAppBar ? topPadding + 80 : 0.0;
      final pictureHeight = (width / shape).clamp(0.0, screen.height * 0.52);
      final visible = pictureHeight - bleed;
      final overlap = (pictureHeight * 0.26).clamp(56.0, 110.0);
      final logoHeight = (screen.height * 0.11).clamp(56.0, 96.0);
      final summaryLines = screen.height < 700 ? 2 : 3;
      // Held at what the fullest item needs, so that the rows under the banner
      // stay where they are as it goes from one item to the next.
      final headerHeight = logoHeight + (26 + 34 + 26) * textScale + 10 + summaryLines * summaryLine + 4;
      final heroHeight = visible - overlap + headerHeight + 12;
      final clearTop = underAppBar ? 0.0 : topPadding;
      return _BannerGeometry(
        stacked: true,
        pictureWidth: width,
        pictureHeight: pictureHeight,
        pictureTop: -bleed,
        heroHeight: heroHeight,
        headerTop: heroHeight - 12 - headerHeight,
        // Lines of a length that reads, however wide the picture over them.
        headerWidth: (width - 32).clamp(0.0, 560.0),
        logoHeight: logoHeight,
        arrowCentre: clearTop + (visible - overlap - clearTop) / 2,
        backArrowLeft: 16,
        backArrowRight: null,
      );
    }

    // Right across, the words over it with a shadow of their own. The picture
    // used to keep to the right, with a band of page beside it for the words
    // and a blurred, masked copy of itself under them - seven layers the size
    // of the picture, which held a gigabyte of GPU memory on a 1440p screen.
    final pictureWidth = width;
    final pictureHeight = pictureWidth / 1.8;
    // The row stands on the picture's lower third, and the whole banner leaves
    // the top of the next row in sight. Never less than the name, the facts
    // and a line or two need.
    final heroHeight = [
      pictureHeight * 0.67,
      screen.height * 0.9 - rowBlock,
    ].reduce((a, b) => a < b ? a : b).clamp(topPadding + 208 * textScale, double.infinity);
    final headerWidth = (width * 0.5).clamp(280.0, 640.0);
    return _BannerGeometry(
      stacked: false,
      pictureWidth: pictureWidth,
      pictureHeight: pictureHeight,
      pictureTop: 0,
      heroHeight: heroHeight,
      headerTop: topPadding + 8,
      headerWidth: headerWidth,
      logoHeight: (screen.height * 0.14).clamp(48.0, 110.0),
      arrowCentre: topPadding + (heroHeight - topPadding) / 2,
      backArrowLeft: null,
      backArrowRight: 16 + 48 + 4,
    );
  }
}

/// A header for one item at a time, over the row of them all.
///
/// The header moves on through the first few items by itself, and holds still
/// for as long as somebody is using the banner: the pointer is over it, the
/// selection is in its row, or a card there is playing its preview. Picking a
/// card shows that card and starts the wait for the next one over; so does an
/// arrow under a mouse, or a swipe across the picture.
class _DetailedBannerState extends ConsumerState<DetailedBanner> {
  late ItemBaseModel _selected = widget.posters.first;
  /// Due when the card shown has had its [kDetailedBannerInterval] in view;
  /// none while the banner is held, so nothing wakes the app then.
  Timer? _timer;

  /// How long the card shown has been in view, not held.
  final Stopwatch _shown = Stopwatch();
  bool _hovering = false;
  bool _rowFocused = false;
  late final CardPreviewController _previews = ref.read(cardPreviewProvider);

  /// Whether the pointer is over the hero - the picture and the words, not the
  /// row of cards under them. The arrows only exist while it is, the way a
  /// row's own do.
  final ValueNotifier<bool> _heroHovered = ValueNotifier(false);

  /// The shape the words make, which the backing behind them is cut to.
  final GlobalKey _wordsShape = GlobalKey();

  List<ItemBaseModel> get _rotation => widget.posters.take(_rotationLimit).toList();

  @override
  void initState() {
    super.initState();
    appInUse.addListener(_syncTimer);
    _heroHovered.addListener(_syncTimer);
    _previews.session.addListener(_syncTimer);
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant DetailedBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.posters.where((item) => item.id == _selected.id).firstOrNull;
    // A refresh hands over new copies; keep the one shown, with its new data.
    _selected = current ?? widget.posters.first;
    _syncTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _settling?.cancel();
    _awaited?.removeListener(_onScrolled);
    _tickerMode?.removeListener(_onTickerMode);
    appInUse.removeListener(_syncTimer);
    _previews.session.removeListener(_syncTimer);
    _heroHovered.dispose();
    super.dispose();
  }

  /// Whether this page is the one on screen; a page over it, or another tab,
  /// turns tickers off.
  bool _onScreen = true;
  ValueListenable<TickerModeData>? _tickerMode;

  void _onTickerMode() {
    _onScreen = _tickerMode?.value.enabled ?? true;
    _syncTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Listened to, not depended on: a page opening over Home or closing again
    // built the banner and its whole row of cards for the sake of a timer.
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(tickerMode, _tickerMode)) {
      _tickerMode?.removeListener(_onTickerMode);
      _tickerMode = tickerMode..addListener(_onTickerMode);
    }
    _onTickerMode();
    // The kept parts read the theme.
    _header.forget();
    _dots.forget();
    _picture.forget();
    _backArrow.forget();
    _nextArrow.forget();
  }

  bool get _held =>
      _hovering || _heroHovered.value || _rowFocused || _previews.session.value != null || !_onScreen || !appInUse.value;

  /// Counts the card's time in view while nothing holds the banner, with
  /// one timer for when it is up; a hold stops both. It used to tick every
  /// quarter second for the page's whole life, held or behind another page.
  void _syncTimer({bool restart = false}) {
    if (!mounted) return;
    final run = _rotation.length >= 2 && !_held;
    if (!restart && run == _shown.isRunning && run == (_timer != null)) return;
    _timer?.cancel();
    _timer = null;
    if (!run) {
      _shown.stop();
      return;
    }
    _shown.start();
    final left = kDetailedBannerInterval - _shown.elapsed;
    _timer = Timer(left.isNegative ? Duration.zero : left, _due);
  }

  void _due() {
    _timer = null;
    if (!mounted) return;
    if (_rotation.length < 2 || _held) return _syncTimer();
    final position = context.findAncestorStateOfType<ScrollableState>()?.position;
    if (position != null && _isAbove(position)) {
      _awaited?.removeListener(_onScrolled);
      _awaited = position..addListener(_onScrolled);
      return;
    }
    _step(1);
  }

  /// The page's place while the banner is scrolled off its top and waits to be
  /// seen again: a turn is a picture the width of the screen to decode.
  ScrollPosition? _awaited;

  /// Whether the page at [position] is past the banner. Worked out from the
  /// page's layout, not from where the banner is drawn: that is a frame behind
  /// when a scroll is heard.
  bool _isAbove(ScrollPosition position) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || !position.hasPixels) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return false;
    return position.pixels >= viewport.getOffsetToReveal(box, 0).offset + box.size.height;
  }

  void _onScrolled() {
    final position = _awaited;
    if (position == null || _isAbove(position)) return;
    position.removeListener(_onScrolled);
    _awaited = null;
    _shown.reset();
    _syncTimer(restart: true);
  }

  /// How long the selection rests on a card before the banner turns to it.
  static const _settleTime = Duration(milliseconds: 250);
  Timer? _settling;

  /// Turns to the card selected in the row; with a remote, once the selection
  /// has come to rest there.
  ///
  /// Every step along the row used to swap the words and fade one picture the
  /// width of the screen into the next, while the row was still moving. On a
  /// television that was most of what made it stutter, for pictures passed by.
  void _showSelected(ItemBaseModel item) {
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) return _show(item);
    _settling?.cancel();
    _settling = Timer(_settleTime, () {
      // The row may have been handed new copies, or lost it, meanwhile.
      final current = widget.posters.where((other) => other.id == item.id).firstOrNull;
      if (mounted && current != null) _show(current);
    });
  }

  void _show(ItemBaseModel item) {
    _settling?.cancel();
    _shown.reset();
    _syncTimer(restart: true);
    if (item.id == _selected.id) return;
    setState(() => _selected = item);
    widget.onSelect(item);
  }

  /// On by [direction] items, round the ends: a rotation has none.
  void _step(int direction) {
    final rotation = _rotation;
    if (rotation.length < 2) return;
    final index = rotation.indexWhere((item) => item.id == _selected.id);
    _show(rotation[(index + direction) % rotation.length]);
  }

  /// Brings the page back to its top.
  ///
  /// The banner's row is the page's first row, and the header it describes
  /// stands above it. Every other row comes to rest at the focus line, a
  /// little above centre, which for this one scrolled the header off the top:
  /// you could pick a card and never see what the banner had to say about it.
  /// Selecting a card in the row shows the banner whole, on a remote as much
  /// as under a pointer - so not [EnsureVisibleHelper.ensureVisible], which
  /// on a remote has one answer for every row.
  ///
  /// After the frame, so this is the last word on where the page is rather
  /// than the first: the row's own traversal settles the card sideways in the
  /// same pass.
  void _revealTop(BuildContext context) {
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (position == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !position.hasPixels || position.pixels == position.minScrollExtent) return;
      position.animateTo(
        position.minScrollExtent,
        duration: const Duration(milliseconds: 275),
        curve: Curves.fastOutSlowIn,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasPointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;
    // A phone's page has its bar of buttons lying over the top of it, see
    // [NestedSliverAppBar]; nothing wider does.
    final underAppBar = AdaptiveLayout.viewSizeOf(context) <= ViewSize.phone;
    final rowBlock = posterCardMetrics(
          context,
          ref,
          artRatio: kWideCardArtRatio,
          portraitRatio: kWideCardArtRatio,
        ).height +
        _rowChrome;
    final value = _selected;
    final rotation = _rotation;

    // Held while the row is being looked through - under the pointer, or
    // holding the selection. Made out here, not in the builder below: that
    // builder runs on every step of a window resize, and the row - most of
    // the banner - came out of it new each time and was built again in full.
    // And kept while it shows the same things: turning to another card is not
    // a change to the row, whose every card was built again for it.
    final row = _row.of((widget.posters, widget.label), () => MouseRegion(
      onEnter: (_) {
        _hovering = true;
        _syncTimer();
      },
      onExit: (_) {
        _hovering = false;
        _syncTimer();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          _rowFocused = focused;
          _syncTimer();
        },
        child: Builder(builder: (context) {
          return FocusProvider(
            autoFocus: true,
            child: PosterRow(
              label: widget.label,
              wideArt: true,
              posters: widget.posters,
              onFocused: (poster) {
                _revealTop(context);
                _showSelected(poster);
              },
            ),
          );
        }),
      ),
    ));

    return LayoutBuilder(
      builder: (context, constraints) {
        // The window's size read in here, where the shape is worked out, and
        // not in the banner's own build: there it rebuilt the row too.
        final screen = MediaQuery.sizeOf(context);
        final topPadding = MediaQuery.paddingOf(context).top;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final geometry = _BannerGeometry.of(
          width: constraints.maxWidth,
          screen: screen,
          topPadding: topPadding,
          underAppBar: underAppBar,
          rowBlock: rowBlock,
          textScale: textScale,
        );
        // Gone by the top of the row, which stands on the picture's lower
        // part and paints the page's colour over it. In hundredths, so that
        // the picture is kept while a window is resized and the fade moves by
        // less than one can see.
        final fadeShare =
            ((geometry.heroHeight + (rotation.length > 1 ? _dotsHeight : 0)) / geometry.pictureHeight).clamp(0.3, 1.0);
        final fadeEnd = (fadeShare * 100).roundToDouble() / 100;
        final picture = _picture.of(
          (value, geometry.stacked, fadeEnd),
          () => _BannerPicture(item: value, stacked: geometry.stacked, fadeEnd: fadeEnd),
        );
        // Down past the words and the dots, to exactly where the row begins:
        // the row paints the page's colour over anything it stands on, and a
        // blur running on under it ended in a line along its top.
        // Where the picture goes: across the top over the words, or to the
        // right of them.
        Widget placed(Widget child) => geometry.stacked
            ? Positioned(top: geometry.pictureTop, left: 0, right: 0, height: geometry.pictureHeight, child: child)
            : Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: geometry.pictureWidth,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: geometry.pictureHeight),
                    child: SizedBox.expand(child: child),
                  ),
                ),
              );
        final lowMemory = ref.watch(lowMemoryProvider.select((value) => value.uses(LowMemoryPart.bannerBlur)));
        final ambientHeight = geometry.heroHeight - geometry.pictureTop + (rotation.length > 1 ? _dotsHeight : 0);
        return Stack(
          // The picture runs up under a phone's bar, out of the banner's box.
          clipBehavior: Clip.none,
          children: [
            if (geometry.stacked)
              Positioned(
                top: geometry.pictureTop,
                left: 0,
                right: 0,
                height: ambientHeight,
                child: _BannerAmbience(item: value, pictureShare: geometry.pictureHeight / ambientHeight),
              ),
            // Low memory mode: the words keep only their shadow.
            if (geometry.stacked || lowMemory)
              placed(picture)
            else
              // Behind the words, the picture gives way inside the shape the
              // words make: partly to the page behind it, partly to a blur of
              // itself - in a box around the words only.
              placed(_PictureBesideWords(
                shape: _wordsShape,
                region: Rect.fromLTRB(
                  0,
                  geometry.headerTop - kBannerWordsReach,
                  16 + geometry.headerWidth + kBannerWordsReach,
                  geometry.heroHeight + kBannerWordsReach,
                ),
                picture: picture,
              )),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _hero(context, geometry, value, showArrows: hasPointer && rotation.length > 1),
                if (rotation.length > 1)
                  _dots.of(
                    (rotation.length, rotation.indexWhere((item) => item.id == value.id), geometry.stacked),
                    () => ExcludeFocus(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        // Under the header, and lined up the way the header is.
                        child: Align(
                          alignment: geometry.stacked ? Alignment.center : Alignment.centerLeft,
                          child: _PageDots(
                            count: rotation.length,
                            current: rotation.indexWhere((item) => item.id == value.id),
                            onTap: (index) => _show(_rotation[index]),
                          ),
                        ),
                      ),
                    ),
                  ),
                row,
                const SizedBox(height: 16),
              ],
            ),
          ],
        );
      },
    );
  }

  // Parts of the banner that do not move with the window's size, kept: the
  // banner is laid out by that size and built again on every step of a window
  // resize, and the words - logo, facts, summary - the dots and the arrows'
  // buttons were built again with it, though on a desktop none of them change.
  final _header = KeptWidget<(ItemBaseModel, bool, double)>();
  final _row = KeptWidget<(List<ItemBaseModel>, String)>();
  final _dots = KeptWidget<(int, int, bool)>();
  final _picture = KeptWidget<(ItemBaseModel, bool, double)>();
  final _backArrow = KeptWidget<void>();
  final _nextArrow = KeptWidget<void>();

  /// The part of the banner that is about one item: room to see its picture,
  /// the words about it, and the ways of getting to the next one by hand.
  Widget _hero(BuildContext context, _BannerGeometry geometry, ItemBaseModel value, {required bool showArrows}) {
    final stacked = geometry.stacked;
    return ExcludeFocus(
      child: MouseRegion(
        onEnter: (_) => _heroHovered.value = true,
        onExit: (_) => _heroHovered.value = false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          // A swipe across the picture is the next one, or the one before. The
          // page only scrolls up and down, so the two never want the same drag.
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            if (velocity.abs() < 200) return;
            final forwards = Directionality.of(context) == TextDirection.ltr ? velocity < 0 : velocity > 0;
            _step(forwards ? 1 : -1);
          },
          child: SizedBox(
            height: geometry.heroHeight,
            child: Stack(
              children: [
                Positioned(
                  top: geometry.headerTop,
                  left: 16,
                  right: stacked ? 16 : null,
                  width: stacked ? null : geometry.headerWidth,
                  bottom: 12,
                  child: BannerTextBacking(
                    key: stacked ? null : _wordsShape,
                    child: AnimatedSwitcher(
                      duration: _crossfade,
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: (current, previous) => Stack(
                        fit: StackFit.expand,
                        children: [...previous, ?current],
                      ),
                      child: Align(
                        key: ValueKey(value.id),
                        alignment: stacked ? Alignment.bottomCenter : Alignment.bottomLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: geometry.headerWidth),
                          child: _header.of(
                            (value, stacked, geometry.logoHeight),
                            () => _BannerHeader(item: value, centered: stacked, logoHeight: geometry.logoHeight),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (showArrows) ...[
                  _StepArrow(
                    left: geometry.backArrowLeft,
                    right: geometry.backArrowRight,
                    centre: geometry.arrowCentre,
                    shown: _heroHovered,
                    button: _backArrow.of(null, () => _StepArrow.makeButton(context, IconsaxPlusLinear.arrow_left_1, () => _step(-1))),
                  ),
                  _StepArrow(
                    right: 16,
                    centre: geometry.arrowCentre,
                    shown: _heroHovered,
                    button: _nextArrow.of(null, () => _StepArrow.makeButton(context, IconsaxPlusLinear.arrow_right_3, () => _step(1))),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades in with [parent] and does not fade out again: on the way out it holds
/// how far in it got.
class _FadeOver extends Animation<double> with AnimationWithParentMixin<double> {
  _FadeOver(this.parent);

  @override
  final Animation<double> parent;

  double _in = 0;

  @override
  double get value {
    if (parent.status.isForwardOrCompleted) _in = parent.value;
    return _in;
  }
}

/// The item's picture, the next one's fading in over it, and faded into the page
/// at its foot.
///
/// On a wide window it runs the whole width under the words, faded only at
/// the bottom on an eased curve ([BannerPictureFade]); the words carry their
/// own shadow to read against it. A flat wash over its lower half once did
/// that job and only turned a bright picture grey. Over the words, on a
/// narrow window, that is [_BannerAmbience]'s job instead, underneath.
class _BannerPicture extends ConsumerWidget {
  const _BannerPicture({required this.item, required this.stacked, this.fadeEnd = 1});

  final ItemBaseModel item;

  /// Over the words, which want its bottom edge faded; rather than beside
  /// them, which wants the left one and the bottom both.
  final bool stacked;

  /// Where, as a share of its height, the picture beside the words has faded
  /// out to the bottom.
  final double fadeEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A television short of memory gives up some sharpness here: under half
    // the memory of the full picture, of which two are kept in a crossfade.
    final small =
        ref.watch(argumentsStateProvider.select((value) => value.leanBackMode)) &&
        ref.watch(lowMemoryProvider.select((value) => value.uses(LowMemoryPart.smallPosters)));
    final layers = AnimatedSwitcher(
      duration: _crossfade,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, ?current],
      ),
      // Over the last one, which stays as it is until it is covered: this is
      // drawn in several parts - above the foot, in its fade, behind the words
      // - and two pictures blending in each were a dozen layers a frame.
      transitionBuilder: (child, animation) => FadeTransition(opacity: _FadeOver(animation), child: child),
      child: WideCardImage(
        key: ValueKey(item.id),
        item: item,
        art: WideCardArt.large(item),
        decodeHeight: small ? 720 : 1080,
        // Cut to another shape, keep the top: heads are up there.
        alignment: const Alignment(0, -0.5),
      ),
    );
    return IgnorePointer(
      child: ExcludeFocus(
        child: stacked
            // The whole width, so only the bottom goes: the fade the wide
            // banner uses takes the left edge too, and on a phone that is a
            // third of the picture. Later than it was, now that there is a
            // blur of the same colours underneath rather than the bare page.
            ? EdgeSafeShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.68, 1.0],
                  colors: [Colors.white, Colors.white, Colors.transparent],
                ).createShader(bounds),
                child: layers,
              )
            // A short fade in from the left: the words' own shape takes the
            // picture away where they need it, and no further.
            : BannerPictureFade(bottomTo: fadeEnd, edge: 0, child: layers),
      ),
    );
  }
}

/// A blur of the item's picture behind a stacked banner, from the top of the
/// picture down past the words.
///
/// The picture used to fade straight into the page, so on a phone the logo,
/// the facts and the summary all stood on flat grey with a picture ending
/// somewhere above them. Fading into a blur of itself, the picture carries on
/// under the words in its own colours. The page's colour comes in over the
/// blur where the words are, enough to read them by, and takes over entirely
/// by the dots.
class _BannerAmbience extends StatelessWidget {
  const _BannerAmbience({required this.item, required this.pictureShare});

  final ItemBaseModel item;

  /// How much of this box, from the top, the sharp picture covers.
  final double pictureShare;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeFocus(
        child: AmbientVeil(
          pictureEnd: pictureShare,
          child: AnimatedSwitcher(
            duration: _crossfade,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, ?current],
            ),
            child: KeyedSubtree(
              key: ValueKey(item.id),
              child: AmbientArtwork(image: WideCardArt.large(item).still),
            ),
          ),
        ),
      ),
    );
  }
}

/// A wide banner's picture with the words' corner of it given way: inside the
/// shape the words make, the sharp picture is wiped out - down to the page and
/// whatever is behind it - and a blur of it shown instead, partly
/// ([BannerPictureMask]).
///
/// Only [region], the words with the shape's reach around them, goes through
/// the masks and the blur, so those are layers that size. The rest of the
/// picture is drawn as it is, with that box cut out of it. The same wipe and
/// blurred copy over the whole picture held hundreds of megabytes of GPU
/// memory on a big screen.
class _PictureBesideWords extends StatelessWidget {
  const _PictureBesideWords({required this.shape, required this.region, required this.picture});

  final GlobalKey shape;

  /// Where, in the picture's box, the words' backing can be.
  final Rect region;

  final Widget picture;

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.isFinite || size.isEmpty) return picture;
        // On whole device pixels, and cut without anti-aliasing on either
        // side: the box and the picture round it then meet without a seam.
        double snap(double value) => (value * ratio).roundToDouble() / ratio;
        final cut = region.intersect(Offset.zero & size);
        if (cut.width <= 0 || cut.height <= 0) return picture;
        final box = Rect.fromLTRB(snap(cut.left), snap(cut.top), snap(cut.right), snap(cut.bottom));
        double along(double start, double part, double whole) => part >= whole ? -1 : 2 * start / (whole - part) - 1;
        // The whole picture, placed so that [box]'s part of it is here.
        Widget inBox() => ClipRect(
              child: OverflowBox(
                alignment: Alignment(along(box.left, box.width, size.width), along(box.top, box.height, size.height)),
                minWidth: size.width,
                maxWidth: size.width,
                minHeight: size.height,
                maxHeight: size.height,
                child: picture,
              ),
            );
        return Stack(
          children: [
            Positioned.fill(
              child: ClipPath(
                clipper: _Outside(box),
                clipBehavior: Clip.hardEdge,
                child: picture,
              ),
            ),
            Positioned.fromRect(
              rect: box,
              child: BannerPictureMask(shape: shape, erase: true, child: inBox()),
            ),
            Positioned.fromRect(
              rect: box,
              // Clipped: a blur spreads past its box, and the mask only
              // covers the box, so what spread showed as a glow along the
              // box's edge where the picture fades.
              child: IgnorePointer(
                child: ClipRect(
                  child: BannerPictureMask(
                    shape: shape,
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: kBannerWordsBlur,
                        sigmaY: kBannerWordsBlur,
                        tileMode: TileMode.decal,
                      ),
                      child: inBox(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Everything but [hole].
class _Outside extends CustomClipper<Path> {
  const _Outside(this.hole);

  final Rect hole;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addRect(hole);

  @override
  bool shouldReclip(_Outside oldClipper) => oldClipper.hole != hole;
}

/// One of the two arrows over the hero, there while the pointer is: the same
/// button, and the same manners, as the ones at the ends of a row.
class _StepArrow extends StatelessWidget {
  const _StepArrow({
    this.left,
    this.right,
    required this.centre,
    required this.shown,
    required this.button,
  });

  final double? left;
  final double? right;
  final double centre;
  final ValueNotifier<bool> shown;

  /// The arrow's button, from [_StepArrow.makeButton]: made by the banner and
  /// kept, as this is placed again on every step of a window resize.
  final Widget button;

  static Widget makeButton(BuildContext context, IconData icon, VoidCallback onTap) => Center(
        child: IconButton.filledTonal(style: lookTonalIconStyle(context), onPressed: onTap, icon: Icon(icon)),
      );

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      right: right,
      top: centre - 24,
      height: 48,
      child: ValueListenableBuilder<bool>(
        valueListenable: shown,
        builder: (context, show, child) => IgnorePointer(
          ignoring: !show,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: child,
          ),
        ),
        child: button,
      ),
    );
  }
}

/// What sets the banner's words off from the picture they stand on: a soft
/// shadow in the page's own colour - dark under light words, light under dark
/// ones - wide enough to take the edge off a busy picture, and a tight one to
/// keep each letter's outline. Drawn with the glyphs, not as a layer the size
/// of the picture, which is what the blurred, masked copy of the picture that
/// used to sit under the words cost.
List<Shadow> _bannerWordsShadow(ColorScheme colors) => [
      Shadow(color: colors.surface.withValues(alpha: 0.75), blurRadius: 18),
      Shadow(color: colors.surface.withValues(alpha: 0.55), blurRadius: 3, offset: const Offset(0, 1)),
    ];

/// What the banner says about the item it is showing: its name, what it is,
/// the facts of it, and as much of its summary as there is room for.
///
/// Laid out from the bottom up in whatever height the hero has for it, so
/// nothing here ever runs on under the row. The summary is the one part that
/// gives: it takes the lines that fit and no more, and goes altogether where
/// there is no room for even one.
class _BannerHeader extends StatelessWidget {
  const _BannerHeader({required this.item, required this.centered, required this.logoHeight});

  final ItemBaseModel item;

  /// Whether the header stands in the middle of its width, as it does under
  /// the picture, rather than against the left.
  final bool centered;

  /// The most a logo stands.
  final double logoHeight;

  /// The most lines the summary takes, whatever the room.
  static const int _summaryLines = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final localized = context.localized;
    final crossAxis = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;

    final name = item.parentBaseModel.name;
    // The episode, the year, whatever says which one of the name this is.
    // Nothing when it says only the name again.
    final label = item.label(localized) ?? "";
    final subtitle = label.isNotEmpty && label != name ? label : null;
    final logo = item.tvPosterLogo;
    final genres = item.overview.genreItems.take(4).map((genre) => genre.name).join('  ·  ');

    final shadows = _bannerWordsShadow(colors);
    final summaryStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurface.withValues(alpha: 0.92),
      height: 1.45,
      shadows: shadows,
    );
    // The words alone: the banner clamps them to a few lines of one style.
    final summary = OverviewReading.plain(item.overview.summary);

    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: crossAxis,
      children: [
        // The name as a picture where there is one, and never taller than a
        // few lines of text: the banner's logo is a heading, not a poster.
        // Either way it is the way into the item, the same as a title link.
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: BannerBackingTarget(child: GestureDetector(
            onTap: () => item.navigateTo(context),
            child: logo != null
                ? ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: logoHeight, maxWidth: 360),
                    child: _ShadowedLogo(
                      shadow: colors.surface,
                      child: FladderImage(
                        image: logo,
                        disableBlur: true,
                        fit: BoxFit.contain,
                        alignment: centered ? Alignment.bottomCenter : Alignment.bottomLeft,
                        placeHolder: const SizedBox(height: 0),
                        imageErrorBuilder: (context, object, stack) => _Title(name: name, textAlign: textAlign),
                      ),
                    ),
                  )
                : _Title(name: name, textAlign: textAlign),
          )),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: BannerBackingTarget(child: Text(
              subtitle,
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.onSurface.withValues(alpha: 0.9),
                fontWeight: FontWeight.w500,
                shadows: shadows,
              ),
            )),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: BannerBackingTarget(child: MetadataLabels(
            officialRating: item.overview.parentalRating,
            productionYear: item.overview.productionYear?.toString(),
            runTime: item.overview.runTime,
            communityRating: item.overview.communityRating,
            alignment: centered ? WrapAlignment.center : WrapAlignment.start,
            shadows: shadows,
          )),
        ),
        if (genres.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: BannerBackingTarget(child: Text(
              genres,
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurface.withValues(alpha: 0.75),
                fontWeight: FontWeight.w500,
                letterSpacing: 0.2,
                shadows: shadows,
              ),
            )),
          ),
        if (summary.isNotEmpty && summaryStyle != null)
          Flexible(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 10.0;
                final lineHeight = _lineHeight(context, summaryStyle);
                final lines = ((constraints.maxHeight - gap) / lineHeight).floor().clamp(0, _summaryLines);
                if (lines == 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: gap),
                  child: BannerBackingTarget(child: Text(
                    summary,
                    textAlign: textAlign,
                    maxLines: lines,
                    overflow: TextOverflow.ellipsis,
                    style: summaryStyle,
                  )),
                );
              },
            ),
          ),
      ],
    );
  }

  /// How tall one line of [style] comes out, at the reader's text size.
  static double _lineHeight(BuildContext context, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final height = painter.preferredLineHeight;
    painter.dispose();
    return height;
  }
}

/// The name written out, for an item without a logo.
class _Title extends StatelessWidget {
  const _Title({required this.name, required this.textAlign});

  final String name;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    // A size to match the window: a heading on a big screen, a line on a
    // small one.
    final style = MediaQuery.sizeOf(context).width >= 1200 ? textTheme.headlineMedium : textTheme.headlineSmall;
    return Text(
      name,
      textAlign: textAlign,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style?.copyWith(
        fontWeight: FontWeight.bold,
        height: 1.15,
        shadows: _bannerWordsShadow(Theme.of(context).colorScheme),
      ),
    );
  }
}

/// A logo over the picture, with a shadow of its own shape: a blurred copy of
/// it in [shadow]'s colour underneath. One filter, on a layer the logo's size.
class _ShadowedLogo extends StatelessWidget {
  const _ShadowedLogo({required this.shadow, required this.child});

  final Color shadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        IgnorePointer(
          child: ImageFiltered(
            imageFilter: ImageFilter.compose(
              outer: ImageFilter.blur(sigmaX: 10, sigmaY: 10, tileMode: TileMode.decal),
              inner: ColorFilter.mode(shadow.withValues(alpha: 0.8), BlendMode.srcIn),
            ),
            child: child,
          ),
        ),
        child,
      ],
    );
  }
}

/// Which of the banner's items is showing: a dot each, the current one drawn
/// out into a bar.
class _PageDots extends StatelessWidget {
  const _PageDots({required this.count, required this.current, required this.onTap});

  final int count;
  final int current;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return PageDots(
      count: count,
      current: current,
      onTap: onTap,
      color: Theme.of(context).colorScheme.onSurface,
    );
  }
}
