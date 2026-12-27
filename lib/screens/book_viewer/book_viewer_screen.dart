import 'package:extended_image/extended_image.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/providers/settings/book_viewer_settings_provider.dart';
import 'package:chudder/screens/book_viewer/book_viewer_controls.dart';
import 'package:chudder/screens/book_viewer/book_viewer_reader.dart'
    if (dart.library.html) 'package:chudder/screens/book_viewer/book_viewer_reader_web.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/themes_data.dart';
import 'package:chudder/util/throttler.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<void> openBookViewer(
  BuildContext context,
  StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider, {
  int? initialPage,
}) async {
  return showTvDialog(
    context: context,
    useRootNavigator: true,
    useSafeArea: false,
    builder: (context) => Dialog.fullscreen(
      child: BookViewerScreen(
        initialPage: initialPage ?? 0,
        provider: provider,
      ),
    ),
  );
}

class BookViewerScreen extends ConsumerStatefulWidget {
  final int initialPage;
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  const BookViewerScreen({required this.provider, this.initialPage = 0, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _BookViewerScreenState();
}

class _BookViewerScreenState extends ConsumerState<BookViewerScreen> {
  final Throttler throttler = Throttler(duration: const Duration(milliseconds: 130));
  final Duration pageAnimDuration = const Duration(milliseconds: 125);
  final Curve pageAnimCurve = Curves.easeInCubic;

  /// The page the open book starts on: where it was read to for the first
  /// one, its beginning for each chapter after it.
  late int startPage = widget.initialPage;
  late ExtendedPageController extendedController = ExtendedPageController(initialPage: startPage);
  late final BookViewController viewController = BookViewController();
  bool outOfRange = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(bookViewerSettingsProvider.notifier).setSavedBrightness());
  }

  @override
  void dispose() {
    extendedController.dispose();
    super.dispose();
  }

  late double lastScale = switch (ref.read(bookViewerSettingsProvider).initZoomState) {
    InitZoomState.contained => 1.0,
    InitZoomState.covered => 1.75,
  };

  late double lastPosition = 0.0;

  @override
  Widget build(BuildContext context) {
    final bookViewerDetails = ref.watch(bookViewerProvider);
    final loading = bookViewerDetails.loading;
    final pages = bookViewerDetails.pages;
    final book = bookViewerDetails.book;
    final bookViewSettings = ref.watch(bookViewerSettingsProvider);
    ref.listen(
      bookViewerProvider.select((value) => value.loading),
      (previous, next) {
        if (previous == true && next == false) {
          ref.read(bookViewerProvider.notifier).updatePlayback(startPage);
        }
      },
    );
    return Theme(
      data: ThemesData.of(context).dark,
      child: PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, result) async {
          await ref.read(bookViewerProvider.notifier).stopPlayback();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (!loading)
                ExtendedImageGesturePageView.builder(
                  // Built anew for another book: kept, it stays on its page.
                  key: ObjectKey(extendedController),
                  itemCount: pages.length + 2,
                  controller: extendedController,
                  canScrollPage: (gestureDetails) {
                    return bookViewSettings.disableScrollOnZoom
                        ? gestureDetails != null
                            ? !(gestureDetails.totalScale! > 1.0)
                            : true
                        : true;
                  },
                  onPageChanged: (value) {
                    final newRange = pages.length + 1 == value || value == 0;
                    if (outOfRange != newRange) {
                      viewController.toggleControls(value: newRange);
                      outOfRange = newRange;
                    }
                    ref.read(bookViewerProvider.notifier).updatePlayback(value);
                  },
                  reverse: bookViewSettings.readDirection == ReadDirection.rightToLeft,
                  itemBuilder: (context, index) {
                    if (pages.length + 1 == index || index == 0) {
                      final atEnd = index >= pages.length;
                      final details = ref.read(widget.provider);
                      return Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: bookViewSettings.readDirection != ReadDirection.leftToRight
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.end,
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (atEnd) ...{
                                Flexible(
                                  child: Text(
                                    context.localized.bookEndOf(book?.name ?? ""),
                                    textAlign: TextAlign.start,
                                    style: Theme.of(context).textTheme.titleLarge,
                                  ),
                                ),
                                if (details.nextChapter(bookViewerDetails.book) != null) ...{
                                  const SizedBox(height: 32),
                                  Flexible(
                                    child: Text(
                                      context.localized.bookNextChapterLabel,
                                      textAlign: TextAlign.start,
                                      style: Theme.of(context).textTheme.titleLarge,
                                    ),
                                  ),
                                  Flexible(
                                    child: LookButton(
                                      role: LookRole.primary,
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      onTap: () async =>
                                          await loadNextBook(details.nextChapter(bookViewerDetails.book)),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.keyboard_arrow_left_rounded),
                                          // The button's content colour, which its
                                          // focus changes; a fixed one stayed put
                                          // on the inverted fill.
                                          Builder(
                                            builder: (context) => Text(
                                              details.nextChapter(bookViewerDetails.book)!.name,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: DefaultTextStyle.of(context).style.color),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                } else ...{
                                  const SizedBox(height: 32),
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.info_rounded),
                                          const SizedBox(width: 16),
                                          Text(context.localized.bookNoNextChapter),
                                        ],
                                      ),
                                    ),
                                  )
                                }
                              } else ...{
                                Flexible(
                                  child: Text(
                                    context.localized.bookStartOf(book?.name ?? ""),
                                    textAlign: TextAlign.start,
                                    style: Theme.of(context).textTheme.titleLarge,
                                  ),
                                ),
                                if (details.previousChapter(bookViewerDetails.book) != null) ...{
                                  const SizedBox(height: 32),
                                  Flexible(
                                    child: Text(
                                      context.localized.bookPreviousChapterLabel,
                                      textAlign: TextAlign.start,
                                      style: Theme.of(context).textTheme.titleLarge,
                                    ),
                                  ),
                                  Flexible(
                                    child: LookButton(
                                      role: LookRole.primary,
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      onTap: () async =>
                                          await loadNextBook(details.previousChapter(bookViewerDetails.book)),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          // The button's content colour, which its
                                          // focus changes; a fixed one stayed put
                                          // on the inverted fill.
                                          Builder(
                                            builder: (context) => Text(
                                              details.previousChapter(bookViewerDetails.book)!.name,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: DefaultTextStyle.of(context).style.color),
                                            ),
                                          ),
                                          const Icon(Icons.keyboard_arrow_right_rounded),
                                        ],
                                      ),
                                    ),
                                  ),
                                } else ...{
                                  const SizedBox(height: 32),
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.info_rounded),
                                          const SizedBox(width: 16),
                                          Text(context.localized.bookFirstChapter),
                                        ],
                                      ),
                                    ),
                                  )
                                }
                              },
                            ],
                          ),
                        ),
                      );
                    } else {
                      return BookViewerReader(
                        index: index,
                        pages: pages,
                        bookViewSettings: bookViewSettings,
                        previousPage: previousPage,
                        nextPage: nextPage,
                        viewController: viewController,
                        lastScale: lastScale,
                        newScale: (value) => lastScale = value,
                      );
                    }
                  },
                ),
              BookViewerControls(
                provider: widget.provider,
                viewController: viewController,
                controller: extendedController,
                loadBook: loadNextBook,
              )
            ],
          ),
        ),
      ),
    );
  }

  Future<void> nextPage() async =>
      throttler.run(() async => await extendedController.nextPage(duration: pageAnimDuration, curve: pageAnimCurve));

  Future<void> previousPage() async => throttler
      .run(() async => await extendedController.previousPage(duration: pageAnimDuration, curve: pageAnimCurve));

  Future<void> loadNextBook(BookModel? book) async {
    final previous = extendedController;
    // A controller of its own: the page view is away while a book loads, with
    // nothing to turn back, and comes back on its controller's first page.
    setState(() {
      startPage = 0;
      extendedController = ExtendedPageController();
    });
    // The page view lets go of it in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    await ref.read(bookViewerProvider.notifier).fetchBook(book);
  }
}
