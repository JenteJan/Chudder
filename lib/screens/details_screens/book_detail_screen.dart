import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/screens/shared/media/external_links_row.dart';
import 'package:chudder/screens/shared/media/poster_list_item.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/util/widget_extensions.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';

/// Marks every one of [books] as [read] or not: a few at a time, as a long
/// series is hundreds of chapters and as many round trips, and only the ones
/// that are not so already.
Future<void> markBooksRead(
  Iterable<BookModel> books, {
  required bool read,
  required Future<Object?> Function(bool read, String id) mark,
}) =>
    // A place kept halfway is let go by the mark too, either way.
    books
        .where((book) => book.userData.played != read || book.userData.playbackPositionTicks > 0)
        .mapConcurrent(4, (book) => mark(read, book.id));

class BookDetailScreen extends ConsumerStatefulWidget {
  final BookModel item;
  const BookDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends ConsumerState<BookDetailScreen> {
  StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> get provider =>
      bookDetailsProvider(widget.item.id);

  Widget _chapter(BuildContext context, BookProviderModel details, BookModel chapter) {
    final current = chapter == details.nextUp;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Opacity(
        opacity: chapter.userData.played ? 0.65 : 1,
        child: Card(
          color: current ? Theme.of(context).colorScheme.surfaceContainerHighest : null,
          child: PosterListItem(
            poster: chapter,
            onPressed: (action, item) => showItemActionsSheet(
              context,
              ref,
              item,
              actions: item.generateActions(
                context,
                ref,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final details = ref.watch(provider);
    final hasChapters = details.book != null && details.chapters.length > 1;
    return DetailScaffold(
      label: widget.item.name,
      item: details.book,
      actions: (context) => details.book?.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.play,
          ItemActions.playFromStart,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      backgroundColor: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
      onRefresh: () async => await ref.read(provider.notifier).fetchDetails(widget.item),
      backDrops: details.cover,
      content: (context, padding) => details.book != null
          ? Padding(
              padding: hasChapters
                  ? EdgeInsets.zero
                  : EdgeInsets.only(bottom: 64 + MediaQuery.paddingOf(context).bottom),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (details.nextUp != null)
                              OverviewHeader(
                                subTitle: details.book?.parentName ?? details.parentModel?.name,
                                name: details.nextUp?.name ?? "",
                                mainButton: Builder(
                                  builder: (context) {
                                    //Wrapped so the correct context is used for refreshing the pages
                                    return MediaPlayButton(
                                      item: details.nextUp!,
                                      onPressed: (restart) async => details.nextUp.play(
                                        context,
                                        ref,
                                        provider: provider,
                                        currentPage: restart ? 0 : null,
                                      ),
                                    );
                                  },
                                ),
                                image: ImagesData(
                                  logo: details.book?.getPosters?.primary,
                                ),
                                productionYear: details.nextUp!.overview.productionYear?.toString(),
                                runTime: details.nextUp!.overview.runTime,
                                genres: details.nextUp!.overview.genreItems,
                                studios: details.nextUp!.overview.studios,
                                officialRating: details.nextUp!.overview.parentalRating,
                                communityRating: details.nextUp!.overview.communityRating,
                              ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (details.parentModel != null)
                                  SelectableIconButton(
                                    onPressed: () async => await details.parentModel?.navigateTo(context),
                                    selected: false,
                                    selectedIcon: IconsaxPlusBold.book,
                                    icon: IconsaxPlusLinear.book,
                                  ),
                                if (details.parentModel != null)
                                  SelectableIconButton(
                                    onPressed: () async => await ref.read(userProvider.notifier).setAsFavorite(
                                        !details.parentModel!.userData.isFavourite, details.parentModel!.id),
                                    selected: details.parentModel!.userData.isFavourite,
                                    selectedIcon: IconsaxPlusBold.heart,
                                    icon: IconsaxPlusLinear.heart,
                                  )
                                else
                                  SelectableIconButton(
                                    onPressed: () async => await ref
                                        .read(userProvider.notifier)
                                        .setAsFavorite(!details.book!.userData.isFavourite, details.book!.id),
                                    selected: details.book!.userData.isFavourite,
                                    selectedIcon: IconsaxPlusBold.heart,
                                    icon: IconsaxPlusLinear.heart,
                                  ),

                                //This one toggles all books in a collection
                                Builder(builder: (context) {
                                  return Tooltip(
                                    message: context.localized.bookMarkAllChaptersRead,
                                    child: SelectableIconButton(
                                      onPressed: () => markBooksRead(
                                        details.allBooks,
                                        read: !details.collectionPlayed,
                                        mark: ref.read(userProvider.notifier).markAsPlayed,
                                      ),
                                      selected: details.collectionPlayed,
                                      selectedIcon: Icons.check_circle_rounded,
                                      icon: Icons.check_circle_outline_rounded,
                                    ),
                                  );
                                }),
                                // Where else the book can be opened, the same
                                // button as on every other details page.
                                LinksMenuButton(links: details.nextUp?.externalLinks() ?? const []),
                              ],
                            )
                          ],
                        ),
                      ),
                    ],
                  ).padding(padding),
                  if (details.nextUp!.overview.summary.isNotEmpty == true)
                    ExpandingText(
                      text: details.nextUp!.overview.summary,
                    ).padding(padding),
                ].addPadding(const EdgeInsets.symmetric(vertical: 16)),
              ),
            )
          : Container(),
      // Built as they scroll in: a long series has hundreds of chapters, each
      // with a cover to load.
      slivers: !hasChapters
          ? null
          : (context, padding) => [
                SliverPadding(
                  padding: padding.add(EdgeInsets.only(top: 32, bottom: 64 + MediaQuery.paddingOf(context).bottom)),
                  sliver: Builder(
                    builder: (parentContext) => SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(context.localized.chapter(details.chapters.length),
                                  style: Theme.of(context).textTheme.titleLarge),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Divider(),
                              ),
                            ],
                          ),
                        ),
                        SliverList.builder(
                          itemCount: details.chapters.length,
                          itemBuilder: (context, index) => _chapter(parentContext, details, details.chapters[index]),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
    );
  }
}
