import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/annotations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/photo_queue_source.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/providers/settings/photo_view_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/screens/photo_viewer/photo_decode_size.dart';
import 'package:chudder/screens/photo_viewer/photo_viewer_controls.dart';
import 'package:chudder/screens/photo_viewer/simple_video_player.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/blur_placeholder_image.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/themes_data.dart';
import 'package:chudder/widgets/navigation_scaffold/components/fladder_app_bar.dart';
import 'package:chudder/widgets/shared/animated_icon.dart';
import 'package:chudder/widgets/shared/elevated_icon.dart';
import 'package:chudder/widgets/shared/hover_widget.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
@RoutePage()
class PhotoViewerScreen extends ConsumerStatefulWidget {
  final List<PhotoModel>? items;
  final String? selected;
  final PhotoQueueSource? photoQueueSource;
  const PhotoViewerScreen({
    this.items,
    @QueryParam("selectedId") this.selected,
    this.photoQueueSource,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<PhotoViewerScreen> with WidgetsBindingObserver {
  late List<PhotoModel> photos = widget.items ?? [];
  late int currentPage =
      photos.indexWhere((value) => value.id == widget.selected).clamp(0, math.max(0, photos.length - 1));
  late final ExtendedPageController controller = ExtendedPageController(initialPage: currentPage);
  double currentScale = 1.0;

  /// The photo last zoomed into, by id: that one is shown in its larger copy.
  String? _zoomedPhoto;
  bool showInterface = true;
  bool toolbarHover = false;

  late final double topPadding = MediaQuery.viewPaddingOf(context).top;
  late final double bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
  int _totalPhotoCount = 0;
  int _nextFetchStartIndex = 0;
  bool _isFetchingMore = false;
  bool _isFetchDepleted = false;
  final Set<String> _loadedPhotoIds = {};

  static const int _fetchThreshold = 5;

  WindowTitleNotifier? _windowTitleNotifier;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
        SystemChrome.setEnabledSystemUIMode(!showInterface ? SystemUiMode.leanBack : SystemUiMode.edgeToEdge,
            overlays: []);
        SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
        ));
      default:
        break;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _totalPhotoCount = photos.length;
    _nextFetchStartIndex = photos.length;
    _loadedPhotoIds.addAll(photos.map((p) => p.id));
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
      _windowTitleNotifier = ref.read(windowTitleProvider.notifier);
      cacheNeighbors(currentPage, 2);
      await _fetchMorePhotos();
    });
  }

  @override
  void dispose() {
    // Left behind, a closed viewer went on setting the system bars each time
    // the app came back, on whatever page was open then.
    WidgetsBinding.instance.removeObserver(this);
    _windowTitleNotifier?.removeTitle(this);
    controller.dispose();
    super.dispose();
  }

  Future<void> removePhoto(ItemBaseModel photo) async {
    if (photos.length == 1) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        photos.removeWhere((other) => other.id == photo.id);
        currentPage = currentPage.clamp(0, photos.length - 1);
        // One less on the server too, ahead of the page still to come.
        _totalPhotoCount = math.max(0, _totalPhotoCount - 1);
        _nextFetchStartIndex = math.max(0, _nextFetchStartIndex - 1);
      });
    }
  }

  /// [photo] in the place it has now: more can have come in, or one gone,
  /// while the server was asked.
  void _replacePhoto(PhotoModel photo) {
    final index = photos.indexWhere((other) => other.id == photo.id);
    if (!mounted || index < 0) return;
    setState(() => photos[index] = photo);
  }

  void _showOverlay({bool? show}) {
    setState(() {
      showInterface = show ?? !showInterface;
    });

    SystemChrome.setEnabledSystemUIMode(
      !showInterface ? SystemUiMode.leanBack : SystemUiMode.edgeToEdge,
      overlays: [],
    );
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
    ));
  }

  GestureConfig _gestureConfigFor(PhotoModel photo) => GestureConfig(
        inertialSpeed: 300,
        initialAlignment: InitialAlignment.center,
        inPageView: true,
        initialScale: 1.0,
        maxScale: 6,
        minScale: 1,
        animationMinScale: 0.1,
        animationMaxScale: 7,
        cacheGesture: false,
        reverseMousePointerScrollDirection: true,
        hitTestBehavior: HitTestBehavior.translucent,
        // The larger copy takes the place of the one on screen once it is
        // decoded; the zoom stays where it is.
        gestureDetailsIsChanged: (details) {
          if (_zoomedPhoto == photo.id || (details?.totalScale ?? 1.0) < photoZoomedInFrom) return;
          setState(() => _zoomedPhoto = photo.id);
        },
      );

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ThemesData.of(context).dark,
      child: PopScope(
        onPopInvokedWithResult: (didPop, result) =>
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge, overlays: []),
        child: MouseRegion(
          opaque: AdaptiveLayout.of(context).isDesktop,
          onEnter: (event) => setState(() => _showOverlay(show: true)),
          onExit: (event) => setState(() => _showOverlay(show: false)),
          child: Scaffold(
            appBar: photos.isEmpty
                ? FladderAppBar(
                    automaticallyImplyLeading: true,
                    isDesktop: AdaptiveLayout.of(context).isDesktop,
                  )
                : null,
            body: photos.isEmpty
                ? EmptyState(icon: IconsaxPlusLinear.gallery, title: context.localized.noItemsToShow)
                : buildViewer(context),
          ),
        ),
      ),
    );
  }

  Widget buildViewer(BuildContext context) {
    final currentPhoto = photos[currentPage];
    final imageHash = currentPhoto.images?.primary?.hash;
    return Stack(
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: ref.watch(photoViewSettingsProvider.select((value) => value.theaterMode)) && imageHash != null
              ? Opacity(
                  key: Key(currentPhoto.id),
                  opacity: 0.7,
                  child: SizedBox.expand(
                    child: Image(
                      fit: BoxFit.cover,
                      // The package's default decode size: drawn across the
                      // whole screen, a little more of the blur's shape shows.
                      image: blurHashImage(imageHash, size: 32),
                    ),
                  ),
                )
              : Container(
                  color: Colors.black,
                ),
        ),
        GestureDetector(
          onTapUp: (details) => _showOverlay(),
          onDoubleTapDown: AdaptiveLayout.of(context).isDesktop
              ? null
              : (details) async {
                  await openOptions(
                    context,
                    currentPhoto,
                    removePhoto,
                  );
                },
          onLongPress: () {
            if (currentPhoto.userData.isFavourite == true) {
              HapticFeedback.lightImpact();
            } else {
              markAsFavourite(currentPhoto, value: true);
              HapticFeedback.heavyImpact();
            }
          },
          child: ExtendedImageGesturePageView.builder(
            itemCount: photos.length,
            controller: controller,
            onPageChanged: (index) {
              setState(() {
                currentPage = index;
                cacheNeighbors(index, 3);
                SystemChrome.setEnabledSystemUIMode(!showInterface ? SystemUiMode.leanBack : SystemUiMode.edgeToEdge,
                    overlays: []);
              });
              if (photos.length - index <= _fetchThreshold) {
                unawaited(_fetchMorePhotos());
              }
              _windowTitleNotifier?.updateTitle(this, "${context.localized.mediaTypePhoto(1)} - ${currentPhoto.title}");
            },
            itemBuilder: (context, index) {
              final photo = photos[index];
              return ExtendedImage(
                key: Key(photo.id),
                fit: BoxFit.contain,
                mode: ExtendedImageMode.gesture,
                initGestureConfigHandler: (state) => _gestureConfigFor(photo),
                handleLoadingProgress: true,
                onDoubleTap: (state) {
                  return;
                },
                gaplessPlayback: true,
                loadStateChanged: (state) {
                  return Stack(
                    alignment: Alignment.center,
                    fit: StackFit.expand,
                    children: [
                      if (state.extendedImageLoadState != LoadState.completed && photo.thumbnail?.primary != null)
                        // The thumbnail the grid already loaded, under the
                        // same cache key, so it is on screen at once rather
                        // than downloaded again beside the original.
                        Positioned.fill(
                          child: Image(
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            image: photo.thumbnail!.primary!.imageProvider,
                          ),
                        ),
                      switch (state.extendedImageLoadState) {
                        LoadState.loading => const Center(
                            child: LookSpinner(),
                          ),
                        LoadState.completed => switch (photo.internalType) {
                            FladderItemType.video => SimpleVideoPlayer(
                                onTapped: _showOverlay,
                                showOverlay: showInterface,
                                video: photos[index],
                              ),
                            _ => state.completedWidget,
                          },
                        LoadState.failed || _ => Align(
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: const EdgeInsets.all(24).copyWith(top: topPadding + 85),
                              child: Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        context.localized.failedToLoadImage,
                                        style: Theme.of(context).textTheme.bodyLarge,
                                      ),
                                      const SizedBox(height: 6),
                                      LookButton(
                                        role: LookRole.secondary,
                                        onTap: () => state.reLoadImage(),
                                        child: Text(context.localized.retry),
                                      )
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      }
                    ],
                  );
                },
                image: _originalProvider(photo),
              );
            },
          ),
        ),
        IgnorePointer(
          ignoring: !showInterface,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 500),
            opacity: showInterface ? 1 : 0,
            child: PhotoViewerControls(
              visible: showInterface,
              padding: EdgeInsets.only(top: topPadding, bottom: bottomPadding),
              currentIndex: currentPage,
              itemCount: photos.length,
              loadingMoreItems: _isFetchingMore,
              totalPhotoCount: _totalPhotoCount,
              pageController: controller,
              photo: currentPhoto,
              toggleOverlay: (value) => setState(() => showInterface = value ?? !showInterface),
              openOptions: () => openOptions(context, currentPhoto, removePhoto),
              onPhotoChanged: _replacePhoto,
            ),
          ),
        ),
        if (AdaptiveLayout.of(context).isDesktop) ...{
          Align(
            alignment: Alignment.centerRight,
            child: HoverWidget(
              child: (visible) => AnimatedOpacity(
                duration: const Duration(milliseconds: 500),
                opacity: visible ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    alignment: Alignment.centerRight,
                    width: 50,
                    height: MediaQuery.sizeOf(context).height * 0.5,
                    // The look's own button over the picture.
                    child: LookIconButton(
                      role: LookRole.secondary,
                      overMedia: true,
                      tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                      onTap: () =>
                          controller.nextPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut),
                      icon: const Icon(IconsaxPlusBold.arrow_right_1),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: HoverWidget(
              child: (visible) => AnimatedOpacity(
                duration: const Duration(milliseconds: 500),
                opacity: visible ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    alignment: Alignment.centerLeft,
                    width: 50,
                    height: MediaQuery.sizeOf(context).height * 0.5,
                    child: LookIconButton(
                      role: LookRole.secondary,
                      overMedia: true,
                      tooltip: MaterialLocalizations.of(context).previousPageTooltip,
                      onTap: () =>
                          controller.previousPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut),
                      icon: const Icon(IconsaxPlusBold.arrow_left),
                    ),
                  ),
                ),
              ),
            ),
          ),
        },
        if (AdaptiveLayout.of(context).isDesktop)
          AnimatedOpacity(
            duration: const Duration(milliseconds: 500),
            opacity: showInterface
                ? 1
                : toolbarHover
                    ? 1
                    : 0,
            child: Align(
              alignment: Alignment.topCenter,
              widthFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.5),
                      Colors.black.withValues(alpha: 0),
                    ],
                  ),
                ),
                height: 45,
                child: MouseRegion(
                  onEnter: (event) => setState(() => toolbarHover = true),
                  onExit: (event) => setState(() => toolbarHover = false),
                  child: const Column(
                    children: [
                      DefaultTitleBar(
                        brightness: Brightness.dark,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Align(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 300),
            opacity: showInterface ? 0 : 1,
            child: AnimatedVisibilityIcon(
              key: Key(currentPhoto.id),
              isFilled: currentPhoto.userData.isFavourite,
              filledIcon: IconsaxPlusBold.heart,
              outlinedIcon: IconsaxPlusLinear.heart,
            ),
          ),
        )
      ],
    );
  }

  Future<void> openOptions(BuildContext context, PhotoModel currentPhoto, Function(ItemBaseModel item) onRemove) =>
      showBottomSheetPill(
        context: context,
        content: (context, scrollController) {
          return ListView(
            shrinkWrap: true,
            controller: scrollController,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Consumer(builder: (context, ref, child) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ElevatedIconButtonLabel(
                          label: context.localized.loop,
                          onPressed: () => ref
                              .read(photoViewSettingsProvider.notifier)
                              .update((state) => state.copyWith(repeat: !state.repeat)),
                          icon: ref.watch(photoViewSettingsProvider.select((value) => value.repeat))
                              ? IconsaxPlusLinear.repeat
                              : IconsaxPlusLinear.repeate_one,
                        ),
                        ElevatedIconButtonLabel(
                          label: context.localized.audio(1),
                          onPressed: () => ref
                              .read(photoViewSettingsProvider.notifier)
                              .update((state) => state.copyWith(mute: !state.mute)),
                          icon: ref.watch(photoViewSettingsProvider.select((value) => value.mute))
                              ? IconsaxPlusLinear.volume_slash
                              : IconsaxPlusLinear.volume_high,
                        ),
                        ElevatedIconButtonLabel(
                          label: context.localized.autoPlay,
                          onPressed: () => ref
                              .read(photoViewSettingsProvider.notifier)
                              .update((state) => state.copyWith(autoPlay: !state.autoPlay)),
                          icon: ref.watch(photoViewSettingsProvider.select((value) => value.autoPlay))
                              ? IconsaxPlusLinear.play_remove
                              : IconsaxPlusLinear.play,
                        ),
                        ElevatedIconButtonLabel(
                          label: context.localized.backgroundBlur,
                          onPressed: () => ref
                              .read(photoViewSettingsProvider.notifier)
                              .update((state) => state.copyWith(theaterMode: !state.theaterMode)),
                          icon: ref.watch(photoViewSettingsProvider.select((value) => value.theaterMode))
                              ? IconsaxPlusLinear.filter_remove
                              : IconsaxPlusLinear.filter,
                        ),
                      ].addInBetween(const SizedBox(width: 16)),
                    );
                  }),
                ),
              ),
              const Divider(),
              ...currentPhoto
                  .generateActions(
                    context,
                    ref,
                    exclude: {
                      ItemActions.details,
                      ItemActions.markPlayed,
                      ItemActions.markUnplayed,
                    },
                    onUserDataChanged: (newData) {
                      if (newData != null) _replacePhoto(currentPhoto.copyWith(userData: newData));
                    },
                    onDeleteSuccesFully: onRemove,
                  )
                  .listTileItems(context, useIcons: true),
            ],
          );
        },
      );

  Future<void> markAsFavourite(PhotoModel photo, {bool? value}) async {
    final favourite = value ?? !photo.userData.isFavourite;
    final response = await ref.read(userProvider.notifier).setAsFavorite(favourite, photo.id);
    if (response?.isSuccessful != true) return;
    _replacePhoto(photo.copyWith(userData: photo.userData.copyWith(isFavourite: favourite)));
  }

  Future<void> _fetchMorePhotos() async {
    if (_isFetchingMore || _isFetchDepleted || widget.photoQueueSource == null) return;
    setState(() => _isFetchingMore = true);
    try {
      // Until there is something new: a page of photos all seen before would
      // leave the last one with nothing to swipe to, and no swipe to ask.
      for (var added = false; !added && !_isFetchDepleted;) {
        final result = await widget.photoQueueSource!.fetchPhotos(
          ref.read,
          startIndex: _nextFetchStartIndex,
        );
        if (!mounted) return;
        final newPhotos = result.items.where((p) => !_loadedPhotoIds.contains(p.id)).toList();
        _loadedPhotoIds.addAll(result.items.map((p) => p.id));
        _nextFetchStartIndex += result.items.length;
        added = newPhotos.isNotEmpty;
        setState(() {
          _totalPhotoCount = result.totalCount;
          photos.addAll(newPhotos);
          _isFetchDepleted = result.last;
        });
      }
    } catch (e, stackTrace) {
      log('Photo queue fetch error: $e\n$stackTrace');
    } finally {
      if (mounted) setState(() => _isFetchingMore = false);
    }
  }

  void cacheNeighbors(int index, int range) {
    if (photos.isEmpty) return;
    photos
        .getRange((index - range).clamp(0, photos.length - 1), (index + range).clamp(0, photos.length - 1))
        .forEach((element) {
      final thumbnail = element.thumbnail?.primary;
      if (thumbnail != null) precacheImage(thumbnail.imageProvider, context);
    });
    if (!AdaptiveLayout.of(context).isDesktop) return;
    final warm = photosToWarm(
      index,
      count: photos.length,
      reach: range,
      cacheBytes: PaintingBinding.instance.imageCache.maximumSizeBytes,
    );
    for (final other in warm) {
      // Exactly what the page will ask for. The bare original was a
      // different cache entry: a full-size decode nobody was shown, which
      // pushed the ones that were out of the image cache.
      precacheImage(_originalProvider(photos[other]), context);
    }
  }

  ImageProvider _originalProvider(PhotoModel photo) {
    final box = photoDecodeBox(
      View.of(context).physicalSize,
      device: ArtworkDevice.current,
      zoomedIn: _zoomedPhoto == photo.id,
    );
    return decodedSmaller(
      CachedNetworkImageProvider(
        photo.images?.primary?.path ?? "",
        cacheManager: CustomCacheManager.forKind(ImageKind.photos),
      ),
      (provider) => ResizeImage(
        provider,
        width: box.width.toInt(),
        height: box.height.toInt(),
        policy: ResizeImagePolicy.fit,
      ),
    );
  }
}
