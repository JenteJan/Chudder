import 'package:flutter/material.dart';

import 'package:extended_image/extended_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/photo_view_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/throttler.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/elevated_icon.dart';
import 'package:chudder/widgets/shared/progress_floating_button.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';
import 'package:chudder/screens/shared/look_style.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class PhotoViewerControls extends ConsumerStatefulWidget {
  final EdgeInsets padding;
  final PhotoModel photo;
  final int itemCount;
  final bool loadingMoreItems;
  final int currentIndex;
  final ValueChanged<PhotoModel> onPhotoChanged;
  final Function() openOptions;
  final ExtendedPageController pageController;
  final int? totalPhotoCount;
  final Function(bool? value)? toggleOverlay;

  /// Whether they are shown, or faded out and only take the keys.
  final bool visible;
  const PhotoViewerControls({
    required this.padding,
    required this.photo,
    required this.pageController,
    required this.loadingMoreItems,
    required this.openOptions,
    required this.onPhotoChanged,
    required this.itemCount,
    required this.currentIndex,
    this.totalPhotoCount,
    this.toggleOverlay,
    this.visible = true,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PhotoViewerControllsState();
}

class _PhotoViewerControllsState extends ConsumerState<PhotoViewerControls> with WindowListener {
  final Throttler throttler = Throttler(duration: const Duration(milliseconds: 130));
  late int currentPage = widget.pageController.page?.round() ?? 0;
  double dragUpDelta = 0.0;

  final controller = TextEditingController();
  late final timerController = RestartableTimerController(ref.read(photoViewSettingsProvider).timer, onTimeout: () {
    if (widget.pageController.page == widget.itemCount - 1) {
      widget.pageController.animateToPage(0, duration: const Duration(milliseconds: 250), curve: Curves.easeInOut);
    } else {
      widget.pageController.nextPage(duration: const Duration(milliseconds: 250), curve: Curves.easeInOut);
    }
  });

  void _resetOnScroll() {
    if (currentPage != widget.pageController.page?.round()) {
      currentPage = widget.pageController.page?.round() ?? 0;
    }
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    widget.pageController.addListener(
      () {
        _resetOnScroll();
        timerController.reset();
      },
    );
  }

  @override
  void onWindowMinimize() {
    timerController.cancel();
    super.onWindowMinimize();
  }

  @override
  void dispose() {
    timerController.dispose();
    if (context.mounted) {
      fullScreenHelper.closeFullScreen(ref.read);
    }
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gradient = [
      Colors.black.withValues(alpha: 0.6),
      Colors.black.withValues(alpha: 0.3),
      Colors.black.withValues(alpha: 0.1),
      Colors.black.withValues(alpha: 0.0),
    ];

    final padding = MediaQuery.paddingOf(context);
    final totalItemCount = widget.totalPhotoCount ?? widget.itemCount;
    return FocusScope(
      autofocus: true,
      child: PopScope(
        onPopInvokedWithResult: (didPop, result) async => await WakelockPlus.disable(),
        child: InputHandler(
          autoFocus: true,
          keyMap: ref.watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)),
          keyMapResult: _onKey,
          child: Stack(
            children: [
              Align(
                alignment: Alignment.topCenter,
                widthFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: gradient,
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.only(top: widget.padding.top),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (AdaptiveLayout.of(context).isDesktop) const SizedBox(height: 25),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12)
                              .add(EdgeInsets.only(left: padding.left, right: padding.right)),
                          child: Row(
                            mainAxisSize: MainAxisSize.max,
                            children: [
                              ElevatedIconButton(
                                onPressed: () => Navigator.of(context).pop(widget.pageController.page?.toInt()),
                                icon: getBackIcon(context),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Tooltip(
                                  message: widget.photo.name,
                                  child: Text(
                                    widget.photo.name,
                                    maxLines: 2,
                                    style:
                                        Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Stack(
                                children: [
                                  Positioned.fill(
                                    child: Container(
                                      decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(8),
                                          color: Theme.of(context).colorScheme.onPrimary),
                                      child: SquareProgressIndicator(
                                        value: widget.currentIndex / (totalItemCount - 1),
                                        borderRadius: 7,
                                        clockwise: false,
                                        color: Theme.of(context).colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(9),
                                    child: Row(
                                      children: [
                                        Text(
                                          "${widget.currentIndex + 1} / ",
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(fontWeight: FontWeight.bold),
                                        ),
                                        if (widget.loadingMoreItems)
                                          const SizedBox.square(
                                            dimension: 16,
                                            child: LookSpinner(),
                                          ),
                                        Text(
                                          "$totalItemCount",
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(fontWeight: FontWeight.bold),
                                        ),
                                      ].addInBetween(const SizedBox(width: 6)),
                                    ),
                                  ),
                                ],
                              ),
                              if (AdaptiveLayout.of(context).isDesktop) ...[
                                const SizedBox(width: 8),
                                const FullScreenButton(),
                              ],
                              const SizedBox(width: 12),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: gradient.reversed.toList(),
                    ),
                  ),
                  width: double.infinity,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: widget.padding.bottom),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding:
                              const EdgeInsets.all(8.0).add(EdgeInsets.only(left: padding.left, right: padding.right)),
                          child: Row(
                            children: [
                              // The same button as the favourite across from
                              // it: a bare icon beside a filled one read as
                              // two kinds of control.
                              SubtleIconButton(
                                onTap: widget.openOptions,
                                tooltip: context.localized.moreOptions,
                                icon: IconsaxPlusLinear.more_square,
                              ),
                              const Spacer(),
                              SelectableIconButton(
                                onPressed: markAsFavourite,
                                selected: false,
                                icon:
                                    widget.photo.userData.isFavourite ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart,
                                iconColor: widget.photo.userData.isFavourite ? kFavouriteRed : null,
                              ),
                              ProgressFloatingButton(
                                controller: timerController,
                                visible: widget.visible,
                                onLongPress: (duration) {
                                  if (duration != null) {
                                    ref
                                        .read(photoViewSettingsProvider.notifier)
                                        .update((state) => state.copyWith(timer: duration));
                                  }
                                },
                              ),
                            ].addPadding(const EdgeInsets.symmetric(horizontal: 8)),
                          ),
                        )
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _onKey(VideoHotKeys value) {
    switch (value) {
      case VideoHotKeys.playPause:
        widget.toggleOverlay?.call(null);
        return true;
      case VideoHotKeys.fullScreen:
        fullScreenHelper.toggleFullScreen(ref.read);
        return true;
      case VideoHotKeys.skipMediaSegment:
        timerController.playPause();
        return true;
      case VideoHotKeys.exit:
        fullScreenHelper.closeFullScreen(ref.read);
        return true;
      case VideoHotKeys.mute:
        ref.read(photoViewSettingsProvider.notifier).update((state) => state.copyWith(mute: !state.mute));
        return true;
      case VideoHotKeys.seekForward:
        throttler.run(
            () => widget.pageController.nextPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      case VideoHotKeys.seekBack:
        throttler.run(() =>
            widget.pageController.previousPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      case VideoHotKeys.nextVideo:
        throttler.run(
            () => widget.pageController.nextPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      case VideoHotKeys.prevVideo:
        throttler.run(() =>
            widget.pageController.previousPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      case VideoHotKeys.nextChapter:
        throttler.run(
            () => widget.pageController.nextPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      case VideoHotKeys.prevChapter:
        throttler.run(() =>
            widget.pageController.previousPage(duration: const Duration(milliseconds: 125), curve: Curves.easeInOut));
        return true;
      default:
        return false;
    }
  }

  Future<void> markAsFavourite() async {
    final photo = widget.photo;
    final response = await ref.read(userProvider.notifier).setAsFavorite(!photo.userData.isFavourite, photo.id);

    // Null when it could not be reached.
    if (!mounted || response?.isSuccessful != true) return;

    widget.onPhotoChanged(photo.copyWith(userData: photo.userData.copyWith(isFavourite: !photo.userData.isFavourite)));
  }
}
