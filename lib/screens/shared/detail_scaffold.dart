import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:palette_generator_master/palette_generator_master.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/routes/zoom_opening.dart';
import 'package:chudder/widgets/shared/edge_faded_image.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/shaders/fade_edges.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/shared/ambient_artwork.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';
import 'package:chudder/widgets/shared/route_of.dart';
import 'package:chudder/widgets/shared/theme_overwrite.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';
import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/util/recent_cache.dart';

/// The smallest the artwork a detail page opens with is allowed to be.
///
/// The floor has to come down on a phone: 450 is half the screen there on its
/// own, so clamping to it undid the shrink entirely. It is low enough now that
/// it only catches a genuinely narrow window - a phone-width backdrop needs
/// more than this, and the band is measured from the backdrop.
double detailArtworkMinHeight(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
  // Capped at the same ceiling its callers clamp against, not at the full
  // height. A window shorter than the minimum - a landscape phone - otherwise
  // produced a lower bound above the upper one, and clamp() throws on that.
  final ceiling = (size.height - 10).clamp(0.0, double.infinity);
  return (isPhone ? 200.0 : 450.0).clamp(0.0, ceiling).toDouble();
}

/// The shape a phone's detail artwork is cut to, wide over tall.
const double _phoneArtworkRatio = 5 / 4;

/// How much of the screen the artwork a detail page opens with covers.
///
/// Measured from the picture, not from the screen: backdrops are 16:9, so at a
/// given width that is all the room one needs. A share of the screen height
/// reserved more than the art could ever fill on a tall phone, and the strip
/// left over sat between the artwork and the title as dead space.
///
/// The header that sits under the artwork measures itself against this, so the
/// two have to agree on the number.
double detailArtworkHeight(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
  if (isPhone) {
    // Not the backdrop's own shape: a whole 16:9 picture across a phone is a
    // strip, and between the buttons over its top and the logo over its foot
    // there was about a finger's width of it left to see. Cut in at the sides
    // instead - see [_TallArtwork] - and never so tall that the play button
    // goes below the fold.
    final floor = detailArtworkMinHeight(context);
    final ceiling = (size.height * 0.4).clamp(floor, size.height - 10).toDouble();
    return (size.width / _phoneArtworkRatio).clamp(floor, ceiling).toDouble();
  }
  // Match the artwork actually on screen: backdrops are 16:9 and cover-fit
  // into this box, so sizing the box from the width means the header can sit
  // exactly on the art and the page continues right below it — instead of
  // reserving a whole screen the artwork never fills on wide windows.
  final artworkWidth = size.width - AdaptiveLayout.of(context).sideBarWidth / 1.5;
  return (artworkWidth / (16 / 9)).clamp(detailArtworkMinHeight(context), size.height - 10).toDouble();
}

/// Whether a window of [size] is portrait-shaped, for a detail page's
/// artwork: taller than it is wide by a margin, and no wider than a single
/// column.
///
/// By the window's shape, not by the kind of device: a whole 16:9 backdrop
/// across a phone held upright is a strip with a lot of page under it, and
/// the same is true of a desktop window dragged tall and narrow. There the
/// backdrop is cut in at the sides to a tall box instead
/// ([detailTallArtworkHeight]).
///
/// Not the poster, which is the shape of such a window: real posters carry
/// their title, a tagline and a block of credits, and drawn behind the page
/// those landed under its own title, facts and buttons. Backdrops nearly
/// never have words on them, and a logo, where the server has one, is the
/// header's own.
bool detailTallArtwork(Size size) => size.width <= 960 && size.width < size.height * 0.8;

/// How tall a portrait window's artwork is drawn: a poster's shape across the
/// window's width, but never more than most of the window, so a tablet held
/// upright still has page under it.
double detailTallArtworkHeight(Size size) => math.min(size.width * 1.5, size.height * 0.8);

/// Room at the top of a detail page's content, [share] of the artwork's
/// height ([detailArtworkHeight]) - the content starts in the backdrop's fade.
///
/// A widget of its own rather than a SizedBox sized in the page's content
/// builder: there the window's size was read for the whole content, and a
/// resize built the whole page again on every step.
class DetailArtworkGap extends StatelessWidget {
  const DetailArtworkGap({required this.share, super.key});

  final double share;

  @override
  Widget build(BuildContext context) => SizedBox(height: detailArtworkHeight(context) * share);
}

/// The colour an image is mostly, from a 64-pixel copy of it.
///
/// The palette package reads every pixel it is handed, on the UI thread, and
/// its `size` does not shrink the decode: a full poster or cover was decoded
/// once more and a few hundred thousand pixels quantised while a page opened
/// or a track changed. Sixty-four pixels give the same colour.
Future<Color?> getDominantColor(ImageProvider imageProvider) async {
  final small = imageProvider is ResizeImage
      ? imageProvider
      : decodedSmaller(
          imageProvider,
          (provider) => ResizeImage(provider, width: 64, height: 64, policy: ResizeImagePolicy.fit),
        );
  final paletteGenerator = await PaletteGeneratorMaster.fromImageProvider(
    small,
    size: const Size(16, 16),
    maximumColorCount: 3,
    generateHarmony: false,
  );

  return paletteGenerator.dominantColor?.color ?? paletteGenerator.vibrantColor?.color;
}

class DetailScaffold extends ConsumerStatefulWidget {
  final String label;
  final String? windowTitle;
  final ItemBaseModel? item;
  final List<ItemAction>? Function(BuildContext context)? actions;
  final Color? backgroundColor;
  final ImagesData? backDrops;
  final Function(BuildContext context, EdgeInsets padding) content;

  /// What comes after [content], as slivers: the parts of a page long enough
  /// that only what is near the screen should be built, like a collection's
  /// posters. Box rows among them that scroll sideways go in a
  /// [DetailColumnClip], as [content] is.
  final List<Widget> Function(BuildContext context, EdgeInsets padding)? slivers;
  final Future<void> Function()? onRefresh;

  /// The items whose change on the server refreshes this page - see
  /// [PullToRefresh.liveUpdates]. The page's [item] when not given; a show's
  /// page adds its seasons and episodes.
  final Iterable<String> Function()? liveIds;

  /// The refresh for such a change, when it should be quieter than
  /// [onRefresh]; [onRefresh] otherwise.
  final Future<void> Function()? liveRefresh;

  /// The refresh for something played or marked, when the page can do with
  /// less than [onRefresh] - see [WatchedRefresh].
  final WatchedRefresh? watched;
  final bool posterFillsContent;
  final Color? dominantColor;
  const DetailScaffold({
    required this.label,
    this.windowTitle,
    this.item,
    this.actions,
    this.backgroundColor,
    required this.content,
    this.slivers,
    this.backDrops,
    this.onRefresh,
    this.liveIds,
    this.liveRefresh,
    this.watched,
    this.posterFillsContent = false,
    this.dominantColor,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DetailScaffoldState();
}

/// The colours pages were last shown in, by the picture each came from.
final RecentCache<String, Color> _imageColors = RecentCache(200);

class _DetailScaffoldState extends ConsumerState<DetailScaffold> {
  late ItemBaseModel? item = widget.item;

  // Chosen up front rather than on the first rebuild. [updateImage] only ever
  // ran from didUpdateWidget, so a page drew its first frame with no artwork at
  // all and got it whenever something else happened to rebuild it - which was
  // the show's own fetch returning, and why the artwork arrived in step with
  // the genres instead of with everything else we already had.
  late List<ImageData>? lastImages = widget.backDrops?.backDrop;
  late ImageData? backgroundImage = _openingBackdrop(widget.backDrops);

  /// Whether the page's own first load has been and gone. Until it has, the
  /// pictures the page is handed are the card's and then the item's own, and
  /// neither is somebody adding artwork - see [didUpdateWidget].
  bool _firstLoadDone = false;

  /// Whether the page has been reloaded since it opened - by a pull, the
  /// menu's reload or an edit. Only then can a backdrop that was not there
  /// before be one somebody added; see [didUpdateWidget].
  bool _reloaded = false;

  /// What the page opens on: one of the backdrops it was handed.
  ///
  /// Not the poster in their place while the page's own load is still to come.
  /// A card from a row that asked for posters only carries no backdrops, and
  /// the poster it fell back to was swapped for the real backdrop a moment
  /// later - one picture turning into another under the reader. Better nothing
  /// for that moment, and the backdrop when it comes; a page with no backdrop
  /// at all still gets its poster once it has loaded.
  ImageData? _openingBackdrop(ImagesData? images) {
    final waiting = widget.onRefresh != null && !_firstLoadDone;
    if (waiting && (images?.backDrop?.isEmpty ?? true)) return null;
    return images?.randomBackDrop;
  }
  Color? dominantColor;

  ImageProvider? _lastRequestedImage;
  String? _lastColorImage;

  /// Whether [DetailScaffold.onRefresh] has run before - see the indicator's
  /// callback in [build].
  bool _loadedOnce = false;

  WindowTitleNotifier? _windowTitleNotifier;

  /// Whether the page is scrolled away from its top, which is when the top
  /// row's buttons get a scrim behind them. A notifier so that only the scrim
  /// rebuilds, and only when this flips - not the page on every scroll frame.
  final ValueNotifier<bool> _scrolled = ValueNotifier(false);

  /// Whether the page's own title has scrolled in under the top row, where
  /// the back button sat on it. The top row then carries the name itself,
  /// and the title under it makes way (see [DetailTitleLine]).
  final ValueNotifier<bool> _titleUnder = ValueNotifier(false);
  final Set<BuildContext> _titleLines = {};
  double _chromeBottom = 0;

  /// How far down the top row's buttons reach: its padding, its tallest
  /// button (the touch back button, 48) and a little air.
  double _chromeExtent(double safeTop, double topBar) => safeTop + topBar + 12 + 48 + 8;

  /// The page's own vertical scroll, as its notifications last came from:
  /// the pages build their scroll views themselves, so this is how the top
  /// row's title gets back to the top of whichever one is scrolled.
  ScrollPosition? _pagePosition;

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      final scrollContext = notification.context;
      if (scrollContext != null && scrollContext.mounted) _pagePosition = Scrollable.maybeOf(scrollContext)?.position;
      _scrolled.value = notification.metrics.pixels > 8;
      _checkTitleSoon();
    }
    return false;
  }

  bool _titleCheckPending = false;

  /// Once the frame the scroll asked for is laid out: the notification comes
  /// before the content has moved, and read then the title is where it was.
  void _checkTitleSoon() {
    if (_titleCheckPending) return;
    _titleCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleCheckPending = false;
      if (mounted) _titleUnder.value = _scrolled.value && _titlesUnderChrome();
    });
  }

  /// Whether every title line on the page has its top above the top row's
  /// lower edge. One position read per line, on a scroll frame.
  bool _titlesUnderChrome() {
    final page = context.findRenderObject();
    if (_titleLines.isEmpty || page is! RenderBox) return false;
    for (final line in _titleLines) {
      final box = line.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return false;
      if (box.localToGlobal(Offset.zero, ancestor: page).dy >= _chromeBottom) return false;
    }
    return true;
  }

  /// Back to the top of the page, from the name in the top row.
  void _scrollToTop() {
    final position = _pagePosition;
    if (position == null || !position.hasPixels) return;
    position.animateTo(position.minScrollExtent, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
  }

  /// The page's route, from [RouteOf]. Asked for with this page's own context
  /// it made the whole page depend on it, and everything on it was built again
  /// each time a page opened over it or closed.
  ModalRoute<dynamic>? _route;

  void _pushTitle() {
    if (!(_route?.isCurrent ?? false)) return;

    final newTitle = widget.windowTitle ?? widget.item?.windowTitle(context.localized) ?? widget.label;
    if (newTitle.isNotEmpty) {
      ref.read(windowTitleProvider.notifier).updateTitle(this, newTitle);
    }
  }

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _windowTitleNotifier = ref.read(windowTitleProvider.notifier);
    _pushTitle();
  }

  @override
  void dispose() {
    _windowTitleNotifier?.removeTitle(this);
    _scrolled.dispose();
    _titleUnder.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DetailScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pushTitle();
    updateImage();
    _updateDominantColor();
    // Identity, not equality: ImagesData's == only counts the backdrops, so a
    // replaced one looked like no change. The key checks below make a
    // same-set rebuild a no-op anyway.
    if (!identical(widget.backDrops, oldWidget.backDrops)) {
      final previousKeys = lastImages?.map((image) => image.key).toSet() ?? const <String>{};
      final fresh = widget.backDrops?.backDrop ?? const <ImageData>[];
      lastImages = fresh;
      final added = fresh.where((image) => !previousKeys.contains(image.key)).toList();
      final current = backgroundImage;
      final stillThere = current != null && fresh.any((image) => image.key == current.key);
      // Only on a reload. Before one the new set is the item's own after the
      // card's - a card from a list that asked for one backdrop of each item,
      // and an item with four - and taking the "new" one swapped the artwork
      // a moment after it had appeared, on every page opened from the
      // library. Waiting for the first load to finish was not enough: the
      // item and the end of the load land in the same frame.
      final mayBeAdded = _reloaded || widget.onRefresh == null;
      if (mayBeAdded && previousKeys.isNotEmpty && added.isNotEmpty) {
        // A backdrop that was not in the set before is one somebody just
        // added - through the metadata editor, most likely - and the reason
        // they are looking at this page is to see it.
        backgroundImage = added.last;
      } else if (!stillThere) {
        // Otherwise keep the picture already on screen if the new set still
        // holds it. These are picked at random, and the page is handed a
        // stand-in set before the real one arrives - so re-picking here
        // swapped the artwork out from under the reader a moment after it
        // appeared, for no reason other than that the list it came from was
        // a different object.
        backgroundImage = _openingBackdrop(widget.backDrops);
      }
    }
    if (widget.item != null && widget.item?.id != item?.id) {
      item = widget.item;
    }
  }

  void updateImage() {
    if (lastImages == null) {
      lastImages = widget.backDrops?.backDrop;
      backgroundImage = _openingBackdrop(widget.backDrops);
    }
  }

  Future<void> _updateDominantColor() async {
    if (widget.dominantColor != null) {
      // Only when it changed. This runs from didUpdateWidget, and a setState
      // there for a colour that is the same as before built the whole page a
      // second time on every rebuild of its parent.
      if (widget.dominantColor != dominantColor) {
        setState(() {
          dominantColor = widget.dominantColor;
        });
      }
      return;
    }
    if (!ref.read(clientSettingsProvider.select((value) => value.deriveColorsFromItem))) return;
    final newImage = widget.item?.getPosters?.primary ?? widget.item?.getPosters?.logo;
    // By what the picture is, not by which copy of it we were handed: a page
    // that swaps the item it is showing - the show page moving between the
    // series and one of its episodes - hands over an equal-but-new instance
    // every time, and re-deriving the palette on each of those both costs a
    // decode and flickers the theme.
    final newKey = newImage == null ? null : "${newImage.key}|${newImage.path}";
    if (newImage == null || newKey == _lastColorImage) return;
    _lastColorImage = newKey;

    // Known from the last time it was shown: the page opens in its colour,
    // rather than being built again in it a moment later.
    final known = _imageColors.get(newKey!);
    if (known != null) {
      dominantColor = known;
      return;
    }

    final provider = newImage.imageProvider;
    _lastRequestedImage = provider;

    final newColor = await getDominantColor(provider);
    if (newColor != null) _imageColors[newKey] = newColor;

    if (!mounted || !identical(_lastRequestedImage, provider)) {
      return;
    }

    setState(() {
      dominantColor = newColor;
    });
  }

  @override
  Widget build(BuildContext context) => RouteOf(
        onRoute: (route) {
          _route = route;
          _pushTitle();
        },
        child: _page(context),
      );

  Widget _page(BuildContext context) {
    // The page reads the window's size through this selector and through the
    // small parts below that are sized by it - the artwork, the page's
    // minimum height - never here. Read here, the whole page was built again
    // on every step of a window being resized. The margin beside the content
    // moves in steps of eight pixels, so the content is rebuilt only when it
    // does - every two hundred pixels of a drag.
    return MediaSizeSelect<double>(
      select: (size) => ((size.width / 25) / 8).round() * 8.0,
      builder: _buildPage,
    );
  }

  Widget _buildPage(BuildContext context, double horizontalBasePadding) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final safeArea = MediaQuery.paddingOf(context);
    final sideBarPadding = AdaptiveLayout.of(context).sideBarWidth;
    final topBarPadding = AdaptiveLayout.of(context).topBarHeight;
    // A phone draws its artwork its own way; see [_TallArtwork].
    final phoneArtwork =
        AdaptiveLayout.viewSizeOf(context) == ViewSize.phone && backgroundImage != null && !widget.posterFillsContent;
    // A film or show the server has no artwork for at all - a replaced file
    // that was never scraped - gets a way to ask for it, for whoever may.
    final images = widget.backDrops;
    final offerMetadataFetch = (item is MovieModel || item is SeriesModel) &&
        (ref.watch(userProvider.select((user) => user?.isAdmin ?? false))) &&
        images != null &&
        images.primary == null &&
        images.thumb == null &&
        (images.backDrop?.isEmpty ?? true);
    final directionalSidePadding = EdgeInsetsDirectional.only(start: sideBarPadding);
    final horizontalPadding = 16.0;
    final contentPadding = EdgeInsets.only(
      left: isRtl ? horizontalBasePadding : sideBarPadding + horizontalPadding + safeArea.left,
      right: isRtl ? sideBarPadding + horizontalPadding + safeArea.right : horizontalBasePadding,
    );
    final topRowPadding = safeArea
        .add(directionalSidePadding.resolve(Directionality.of(context)))
        .add(EdgeInsets.only(top: topBarPadding))
        .add(EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 12));
    _chromeBottom = _chromeExtent(safeArea.top, topBarPadding);

    // What the opening zoom draws from: a picture of the page, taken again
    // when anything on it changes. See [ZoomOpening].
    return ZoomOpeningProbe(
      child: ThemeOverwrite(
        color: dominantColor,
        child: (context) => PullToRefresh(
          onRefresh: () async {
            // The first call is the page's own first load. Re-rolling the
            // artwork after that swapped the picture out a moment after it
            // appeared, and rebuilt the whole page to do it.
            final firstLoad = !_loadedOnce;
            _loadedOnce = true;
            if (!firstLoad) _reloaded = true;
            await widget.onRefresh?.call();
            if (mounted && firstLoad) {
              _firstLoadDone = true;
              // Loaded with no backdrop at all: the poster stands in, as it
              // always has - see [_openingBackdrop].
              if (backgroundImage == null && widget.backDrops?.randomBackDrop != null) {
                setState(() => backgroundImage = widget.backDrops?.randomBackDrop);
              }
            }
            if (mounted && !firstLoad) {
              setState(() {
                if (widget.backDrops?.backDrop?.contains(backgroundImage) == true) {
                  backgroundImage = widget.backDrops?.randomBackDrop;
                }
              });
            }
          },
          refreshOnStart: true,
          watched: widget.watched,
          // Straight to the page's own refresh, not through the one above: a
          // change on the server is no reason to deal another backdrop.
          liveUpdates: widget.onRefresh == null
              ? null
              : LiveLibraryUpdates(
                  affects: (change) => change.concerns(widget.liveIds?.call().toList() ?? [?widget.item?.id]),
                  refresh: (_) async => await (widget.liveRefresh ?? widget.onRefresh)?.call(),
                ),
          child: (context) => Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            extendBodyBehindAppBar: true,
            // The same traversal Home's pages get. A detail page is a root
            // route of its own, and without this a remote had no way up from
            // the page to the buttons in the top corners, or across to the bar.
            body: FocusTraversalGroup(
              policy: GlobalFallbackTraversalPolicy(),
              child: Stack(
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    // The page's scope, round its slivers too: a remote lands in the
                    // content when the page opens.
                    child: FocusScope(
                      autofocus: true,
                      // The top row's buttons float over the content: a pinned
                      // heading stops below them, and what focus brings into
                      // view comes to rest clear of them.
                      child: ChromeInset(
                        extent: _chromeExtent(safeArea.top, topBarPadding),
                        child: CustomScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          scrollCacheExtent: posterCacheExtent(ref),
                          // Each sliver under the next: the head's artwork runs on past
                          // the header, and what follows it - a grid of posters - sits
                          // on that artwork's fade, as it did in one column.
                          paintOrder: SliverPaintOrder.lastIsTop,
                          slivers: [
                            SliverChromeInset(extent: _chromeExtent(safeArea.top, topBarPadding)),
                            _SliverOverhang(
                              child: Stack(
                                // The artwork is laid out beside the content, not
                                // under it, so a page with slivers after its head
                                // does not have its head stretched to the artwork's
                                // height; what reaches past the head is drawn anyway.
                                clipBehavior: Clip.none,
                                children: [
                                  if (offerMetadataFetch)
                                    Positioned(
                                      top: topBarPadding + safeArea.top + 72,
                                      left: sideBarPadding,
                                      right: 0,
                                      child: Center(
                                        child: LookButton(
                                          role: LookRole.secondary,
                                          onTap: () async {
                                            final pageItem = item;
                                            if (pageItem == null) return;
                                            await showRefreshPopup(context, pageItem.id, pageItem.name);
                                            // The server takes a moment; the page reads
                                            // the item again once it has had it.
                                            await Future<void>.delayed(const Duration(seconds: 3));
                                            _reloaded = true;
                                            if (mounted) await widget.onRefresh?.call();
                                          },
                                          icon: const Icon(IconsaxPlusLinear.global_refresh),
                                          child: Text(context.localized.refreshMetadata),
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    right: 0,
                                    child: _DetailArtworkBand(
                                      image: backgroundImage,
                                      phoneArtwork: phoneArtwork,
                                      posterFillsContent: widget.posterFillsContent,
                                    ),
                                  ),
                                  if (widget.backgroundColor case final color?)
                                    MediaSizeSelect<double>(
                                      select: (size) => size.height,
                                      builder: (context, height) => Positioned(
                                        top: 0,
                                        left: 0,
                                        right: 0,
                                        height: height,
                                        child: ColoredBox(color: color),
                                      ),
                                    ),
                                  WindowSized(
                                    // A screen at least, on its own; with slivers after it
                                    // the page floor at the end makes up the rest.
                                    constraints: (context) => BoxConstraints(
                                      minHeight: widget.slivers == null ? MediaQuery.sizeOf(context).height : 0,
                                    ),
                                    // Clear of the phone's bottom bar, and of the
                                    // player bar when one is up.
                                    child: Padding(
                                      padding: EdgeInsets.only(bottom: widget.slivers == null ? safeArea.bottom : 0),
                                      child: DetailColumnClip(
                                        child: widget.content(
                                          context,
                                          contentPadding,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (widget.slivers case final slivers?) ...[
                              ...slivers(context, contentPadding),
                              SliverToBoxAdapter(child: SizedBox(height: safeArea.bottom)),
                              // A screen at least, head and slivers together,
                              // as the head alone is when there are none.
                              MediaSizeSelect<double>(
                                select: (size) => size.height,
                                builder: (context, height) => _SliverPageFloor(minScrollExtent: height),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Scrolled, the top row's buttons sat straight on whatever
                  // passed under them - the back arrow on a genre chip, the
                  // pill over the pickers. A scrim from the page's own colour
                  // fades in behind them once the page leaves its top.
                  //
                  // A soft shade, as on the overview pages: the buttons carry
                  // their own panes, and a solid band of the page's colour
                  // read as a lid (in a light theme, a hard white slab).
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _scrolled,
                        builder: (context, scrolled, child) => AnimatedOpacity(
                          opacity: scrolled ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: child,
                        ),
                        child: const ChromeVeil.top(),
                      ),
                    ),
                  ),
                  // Top row: the same bar as Home's - the back button where
                  // Home has its menu, then SyncPlay, Cast and this page's
                  // menu as separate round buttons where Home has SyncPlay,
                  // Cast and the profile. The download button and the profile
                  // used to sit here too, in one pill: downloading is in the
                  // menu (with its progress), the profile is on Home.
                  IconTheme(
                    data: IconThemeData(color: Theme.of(context).colorScheme.onSurface),
                    child: Padding(
                      padding: topRowPadding,
                      child: SizedBox(
                        height: ChromeIconButton.backgroundSize,
                        child: Row(
                          spacing: 12,
                          children: [
                            // A remote has its own back button, so this one is
                            // only clutter there.
                            if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
                              frostChrome(
                                context,
                                IconButton.filledTonal(
                                  style: chromeButtonStyle(context).copyWith(
                                    shape: const WidgetStatePropertyAll(CircleBorder()),
                                  ),
                                  onPressed: () => context.router.popBack(),
                                  icon: const BackButtonIcon(),
                                ),
                              ),
                            Expanded(
                              child: _TopRowTitle(title: widget.label, shown: _titleUnder, onTap: _scrollToTop),
                            ),
                            const PlaybackChromeActions(),
                            if (item != null || widget.actions != null || widget.onRefresh != null)
                              Builder(
                                builder: (context) {
                                  // Reload lives in the menu rather than as a
                                  // button of its own: pull-to-refresh and every
                                  // action already reload the page.
                                  //
                                  // Made when the menu is asked for: it is a
                                  // dozen buttons, made again on every build of
                                  // the page for a menu that is hardly opened.
                                  List<ItemAction> menu() => [
                                    ...?widget.actions?.call(context),
                                    if (widget.onRefresh != null) ...[
                                      ItemActionDivider(),
                                      ItemActionButton(
                                        icon: const Icon(IconsaxPlusLinear.refresh),
                                        label: Text(context.localized.refresh),
                                        action: () => context.refreshData(),
                                      ),
                                    ],
                                  ];
                                  // The same sheet as the play row's own menu:
                                  // the state buttons on top, the page's other
                                  // actions (downloading among them) under them.
                                  final pageItem = item;
                                  return ChromeIconButton(
                                    background: true,
                                    tooltip: context.localized.moreOptions,
                                    onTap: () {
                                      final actions = menu();
                                      if (actions.isEmpty) return;
                                      if (pageItem != null) {
                                        showItemActionsSheet(context, ref, pageItem, actions: actions);
                                        return;
                                      }
                                      showBottomSheetPill(
                                        context: context,
                                        content: (context, scrollController) => ListView(
                                          controller: scrollController,
                                          shrinkWrap: true,
                                          children: actions.listTileItems(context, useIcons: true),
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.more_vert_rounded),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The name in the top row, once the page's own title has scrolled in under
/// it: the back button sat on the title, and the title was nowhere to read.
/// On a pane of its own, as the buttons beside it are: the page puts no
/// shade behind its top row (see [ChromeVeil.top]). A tap on it goes back to
/// the top of the page, where the title it stands for is.
class _TopRowTitle extends StatelessWidget {
  const _TopRowTitle({required this.title, required this.shown, required this.onTap});

  final String title;
  final ValueNotifier<bool> shown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold);
    final radius = BorderRadius.circular(ChromeIconButton.backgroundSize / 2);
    return ValueListenableBuilder<bool>(
      valueListenable: shown,
      builder: (context, shown, child) => IgnorePointer(
        ignoring: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
      ),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: frostChrome(
          context,
          radius: radius,
          Semantics(
            button: true,
            onTapHint: context.localized.scrollToTop,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: DecoratedBox(
                decoration: BoxDecoration(color: chromeOverArtFill(context), borderRadius: radius),
                child: SizedBox(
                  height: ChromeIconButton.backgroundSize,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Center(
                      widthFactor: 1,
                      child: Text(title, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A line of a detail page's title. Once every one of them has scrolled in
/// under the top row, the row carries the name and these make way, rather
/// than sit under the back button.
class DetailTitleLine extends StatefulWidget {
  const DetailTitleLine({required this.child, super.key});

  final Widget child;

  @override
  State<DetailTitleLine> createState() => _DetailTitleLineState();
}

class _DetailTitleLineState extends State<DetailTitleLine> {
  _DetailScaffoldState? _page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = context.findAncestorStateOfType<_DetailScaffoldState>();
    if (identical(page, _page)) return;
    _page?._titleLines.remove(context);
    page?._titleLines.add(context);
    _page = page;
  }

  @override
  void dispose() {
    _page?._titleLines.remove(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    if (page == null) return widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: page._titleUnder,
      builder: (context, under, child) => AnimatedOpacity(
        opacity: under ? 0 : 1,
        duration: const Duration(milliseconds: 150),
        child: child,
      ),
      child: widget.child,
    );
  }
}

/// The artwork a detail page opens with: the backdrop, its blurred ground and
/// the fade into the page, sized by the window.
///
/// Its own widget so that it is the one part of the page a resize builds
/// again - the page around it reads no size of its own.
class _DetailArtworkBand extends StatelessWidget {
  const _DetailArtworkBand({required this.image, required this.phoneArtwork, required this.posterFillsContent});

  final ImageData? image;
  final bool phoneArtwork;
  final bool posterFillsContent;

  @override
  Widget build(BuildContext context) {
    final image = this.image;
    final size = MediaQuery.sizeOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final maxHeight = detailArtworkHeight(context);
    if (image != null && !posterFillsContent && detailTallArtwork(size)) {
      final height = detailTallArtworkHeight(size);
      final ratio = MediaQuery.devicePixelRatioOf(context);
      return _TallArtwork(
        image: image,
        height: height,
        // Down past the facts under the title, to about the play button.
        ambientHeight: height * 1.3,
        // The title starts in the band's lower part on every layout - a
        // phone's a quarter from its foot, a wider window's standing on it -
        // and the picture runs on behind it and everything under it.
        wordsFrom: maxHeight * 0.6,
        // Cut in at the sides, so the decode is the tall box's height across
        // the picture's own width. In steps, so a resize does not decode it
        // again on every one, and never past the picture's own size: a 1080p
        // backdrop, as the server sends it, is decoded as it is.
        picture: decodedSmaller(
          image.imageProvider,
          (provider) => CoverResizeImage(
            provider,
            width: decodeBucket(size.width * ratio),
            height: decodeBucket(height * ratio).clamp(1, 1440),
          ),
        ),
      );
    }
    final sideBarPadding = AdaptiveLayout.of(context).sideBarWidth;
    final topBarPadding = AdaptiveLayout.of(context).topBarHeight;
    // What the sharp backdrop actually needs at this width, never more than
    // the band leaves room for. On anything wider than a phone this is the
    // band's own height - [detailArtworkHeight] is measured the same way -
    // so only a phone, where the band has a floor, has room to spare.
    final backdropRoom = (maxHeight - (20 + topBarPadding)).clamp(0.0, maxHeight);
    final backdropHeight = ((size.width - sideBarPadding / 1.5) / (16 / 9)).clamp(0.0, backdropRoom);
    return phoneArtwork
        ? _TallArtwork(
            image: image!,
            height: maxHeight,
            ambientHeight: maxHeight * 2,
            // Decoded for the screen it is on: the wider layout's third-off
            // decode is a picture that is mostly blurred and scaled down
            // anyway, and on a phone at its full width it came out soft.
            picture: decodedSmaller(
              image.imageProvider,
              (provider) => ResizeImage(
                provider,
                height: decodeBucket(maxHeight * MediaQuery.devicePixelRatioOf(context)).clamp(1, 1440),
              ),
            ),
          )
        : Stack(
            children: [
              SizedBox(
                height: maxHeight,
                width: size.width,
                child: FladderImage(
                  image: image,
                  blurOnly: !posterFillsContent,
                ),
              ),
              if (image != null && !posterFillsContent)
                SizedBox(
                  height: maxHeight,
                  width: size.width,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: sideBarPadding / 1.5,
                      top: topBarPadding / 1.5,
                    ),
                    // Sits at the top of the band. The band is measured
                    // from the picture rather than the other way around
                    // (see [detailArtworkHeight]), so there is nothing
                    // below it worth centring in.
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: RepaintBoundary(
                        child: SizedBox(
                          width: double.infinity,
                          height: backdropHeight,
                          child: DetailBackdropImage(
                            fades: EdgeFades(
                              left: sideBarPadding > 0 && !isRtl ? 0.05 : 0.0,
                              right: sideBarPadding > 0 && isRtl ? 0.05 : 0.0,
                              top: topBarPadding > 0 ? 0.1 : 0.0,
                              bottom: 0.2,
                            ),
                            image: decodedSmaller(
                              image.imageProvider,
                              // In steps (see [decodeBucket]): decoded at every height the
                              // band passes through, a resize decoded the whole backdrop
                              // again on every step of it.
                              (provider) => ResizeImage(provider, height: decodeBucket(maxHeight / 1.5)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Container(
                width: double.infinity,
                height: maxHeight + 10,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: posterFillsContent
                        ? [
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0),
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
                            Theme.of(context).colorScheme.surface.withValues(alpha: 1),
                          ]
                        : [
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0),
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0.10),
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0.35),
                            Theme.of(context).colorScheme.surface.withValues(alpha: 0.85),
                            Theme.of(context).colorScheme.surface,
                          ],
                  ),
                ),
              ),
            ],
          );
  }
}

/// Clips a detail page's content to the column beside the side bar, so a row
/// that scrolls sideways ends at the bar instead of running on under it. The
/// artwork band above is not clipped; it is meant to run under the bar.
class DetailColumnClip extends StatelessWidget {
  const DetailColumnClip({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final sideBar = AdaptiveLayout.of(context).sideBarWidth;
    if (sideBar <= 0) return child;
    return ClipRect(
      clipper: _ColumnClipper(sideBar + 6, Directionality.of(context)),
      child: child,
    );
  }
}

class _ColumnClipper extends CustomClipper<Rect> {
  _ColumnClipper(this.start, this.direction);

  final double start;
  final TextDirection direction;

  @override
  Rect getClip(Size size) {
    // Open above and below: only the side the bar is on is cut. Focus marks
    // and shadows that reach past the top or bottom keep their room.
    const far = 100000.0;
    return direction == TextDirection.rtl
        ? Rect.fromLTRB(-far, -far, size.width - start, size.height + far)
        : Rect.fromLTRB(start, -far, size.width + far, size.height + far);
  }

  @override
  bool shouldReclip(_ColumnClipper old) => old.start != start || old.direction != direction;
}

/// A detail page's artwork in a tall window: the picture across the whole
/// width from the window's top edge, cut in at the sides, over a blur of
/// itself that runs on down behind the header: a phone's band, or the tall
/// box of a portrait window (see [detailTallArtwork]).
///
/// The wider layout's recipe did not survive being shrunk. Its backdrop was a
/// 16:9 strip, scaled down again inside the band, faded at three edges and
/// then under a gradient that was a third of the way to the page's colour by
/// the middle of the picture. On a phone the buttons cover the top of that
/// strip and the logo its foot, and what was left was a dim smear.
///
/// So the picture is full-width and full strength down to its lower edge, and
/// fades into a blurred copy of itself rather than into the page. The words
/// get their own backing - a veil over the blur where they stand - instead of
/// one gradient over everything, the picture included.
class _TallArtwork extends StatelessWidget {
  const _TallArtwork({
    required this.image,
    required this.picture,
    required this.height,
    required this.ambientHeight,
    this.wordsFrom,
  });

  /// The picture, for its blurred copy.
  final ImageData image;

  /// The sharp picture, decoded at the size it is drawn.
  final ImageProvider picture;

  /// The sharp picture's height; the blur carries on below it, down to
  /// [ambientHeight].
  final double height;
  final double ambientHeight;

  /// Where the title starts, for a picture that runs on behind it and the
  /// words under it: the page's colour comes in over the picture from a
  /// little above here, so they stay readable on a bright picture.
  final double? wordsFrom;

  @override
  Widget build(BuildContext context) {
    final wordsFrom = this.wordsFrom;
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    // As [AmbientVeil]: dark text wants more of the page behind it.
    final shade = theme.brightness == Brightness.light ? 0.7 : 0.55;
    return SizedBox(
      height: ambientHeight,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AmbientVeil(pictureEnd: height / ambientHeight, child: AmbientArtwork(image: image)),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: height,
            child: RepaintBoundary(
              // Cover-fit across the width, so the sides go and the middle
              // stays.
              child: DetailBackdropImage(fades: const EdgeFades(bottom: 0.3), image: picture),
            ),
          ),
          if (wordsFrom != null && wordsFrom < height)
            // Over the blur below the picture too, not only the picture: it
            // ends where the blur has gone and the page's own colour is all
            // there is under it, so it ends on nothing. Stopped at the
            // picture's foot it left a line across a light page.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    // Eased in over the band above the words, so the shade
                    // has no edge of its own on the picture.
                    stops: [
                      ((wordsFrom - height * 0.25) / ambientHeight).clamp(0.0, 1.0),
                      ((wordsFrom - height * 0.1) / ambientHeight).clamp(0.0, 1.0),
                      (wordsFrom / ambientHeight).clamp(0.0, 1.0),
                      height / ambientHeight,
                    ],
                    colors: [
                      surface.withValues(alpha: 0),
                      surface.withValues(alpha: shade * 0.35),
                      surface.withValues(alpha: shade * 0.75),
                      surface.withValues(alpha: shade),
                    ],
                  ),
                ),
              ),
            ),
          // Only as much as the status bar needs to stand out against a
          // bright sky - the page's one top shade (see [ChromeVeil]); the
          // buttons carry their own panes.
          const Positioned(top: 0, left: 0, right: 0, child: ChromeVeil.top()),
        ],
      ),
    );
  }
}

/// The sharp backdrop at the top of a detail page.
///
/// A short fade in over the blurred copy underneath the first time a picture
/// shows, and none at all for a picture already in memory. It was a
/// [FadeInImage] whose placeholder was this same picture: both arrived on the
/// same frame, so the artwork appeared, faded out for 300ms and back in for
/// 700ms, and was only whole a second after it had loaded.
///
/// Only the first time. The picture is decoded at a size taken from the
/// window, so every resize of the window - or of the sidebar next to it - is a
/// new [image]. What is on screen stays there until the new decode lands
/// ([Image.gaplessPlayback]) rather than blinking out to the blur and fading
/// back, and a picture that has shown once is never faded again.
/// The page's sharp artwork, its edges faded into the blur around it.
///
/// Drawn in one pass, with the fade made as it is drawn - see
/// [EdgeFadedImage] for why it no longer goes through [FadeEdges].
class DetailBackdropImage extends StatelessWidget {
  const DetailBackdropImage({required this.image, this.fades = const EdgeFades(), super.key});

  final ImageProvider image;
  final EdgeFades fades;

  @override
  Widget build(BuildContext context) => EdgeFadedImage(
        image: image,
        fades: fades,
        alignment: Alignment.topCenter,
        fadeIn: kImageFadeIn,
      );
}

/// A detail page's head as a sliver: laid out at its own height, but drawn
/// for a screen further down, where its artwork reaches past the header
/// into what follows. Without that the artwork's lower half vanished at once
/// as soon as the header itself had scrolled off the top.
class _SliverOverhang extends SingleChildRenderObjectWidget {
  const _SliverOverhang({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSliverOverhang();
}

class _RenderSliverOverhang extends RenderSliverSingleBoxAdapter {
  /// A screen's worth: the viewport's own length, taken from the layout
  /// rather than from the window's size, which the page no longer reads.
  double get _overhang => constraints.viewportMainAxisExtent;

  @override
  void performLayout() {
    final box = child;
    if (box == null) {
      geometry = SliverGeometry.zero;
      return;
    }
    box.layout(constraints.asBoxConstraints(), parentUsesSize: true);
    final extent = switch (constraints.axis) {
      Axis.vertical => box.size.height,
      Axis.horizontal => box.size.width,
    };
    final paintExtent = calculatePaintOffset(constraints, from: 0, to: extent);
    geometry = SliverGeometry(
      scrollExtent: extent,
      // The overhang is not claimed as painted extent: the viewport would
      // hand it to the next sliver as overlap, and a sticky header there
      // moves down out of its way.
      paintExtent: paintExtent,
      maxPaintExtent: extent,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      hasVisualOverflow: true,
      // Drawn on while the overhang is on screen, though the head is not.
      visible: calculatePaintOffset(constraints, from: 0, to: extent + _overhang) > 0,
    );
    setChildParentData(box, constraints, geometry!);
  }
}

/// The room a page lacks to be [minScrollExtent] long, after everything
/// before it: nothing once the page is that long. Laid out from what the
/// slivers before it measure, so it needs no rebuild as they grow.
class _SliverPageFloor extends LeafRenderObjectWidget {
  const _SliverPageFloor({required this.minScrollExtent});

  final double minScrollExtent;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSliverPageFloor(minScrollExtent);

  @override
  void updateRenderObject(BuildContext context, _RenderSliverPageFloor renderObject) {
    renderObject.minScrollExtent = minScrollExtent;
  }
}

class _RenderSliverPageFloor extends RenderSliver {
  _RenderSliverPageFloor(this._minScrollExtent);

  double _minScrollExtent;
  set minScrollExtent(double value) {
    if (value == _minScrollExtent) return;
    _minScrollExtent = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final extent = math.max(0.0, _minScrollExtent - constraints.precedingScrollExtent);
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintExtent: calculatePaintOffset(constraints, from: 0, to: extent),
      maxPaintExtent: extent,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
    );
  }
}
