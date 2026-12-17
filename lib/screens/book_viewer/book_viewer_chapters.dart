import 'package:chudder/models/book_model.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/items/book_details_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/modal_side_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

Future<void> showBookViewerChapters(
    BuildContext context, StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider,
    {Function(BookModel book)? onPressed}) async {
  if (AdaptiveLayout.of(context).isDesktop) {
    // The side sheet's header names it, in every panel's title.
    return showModalSideSheet(context,
        header: Text(context.localized.chapter(2)),
        content: BookViewerChapters(
          provider: provider,
          onPressed: onPressed,
        ));
  } else {
    return showLookModalBottomSheet(
      context: context,
      builder: (context) => LookSheet(
        title: context.localized.chapter(2),
        child: BookViewerChapters(
          provider: provider,
          onPressed: onPressed,
        ),
      ),
    );
  }
}

class BookViewerChapters extends ConsumerWidget {
  final StateNotifierProvider<BookDetailsProviderNotifier, BookProviderModel> provider;
  final Function(BookModel book)? onPressed;
  const BookViewerChapters({required this.provider, this.onPressed, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentBook = ref.watchEveryCopy(bookViewerProvider, (value) => value.book);
    final chapters = ref.watch(provider.select((value) => value.chapters));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              ...chapters.map(
                (book) {
                  final bool current = currentBook == book;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Card(
                        elevation: current ? 10 : 3,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 80),
                          alignment: Alignment.center,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            leading: AspectRatio(
                              aspectRatio: 1,
                              child: Card(
                                child: FladderImage(
                                  image: book.getPosters?.primary,
                                ),
                              ),
                            ),
                            title: Text(book.name),
                            trailing: current
                                ? Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                    child: Icon(
                                      Icons.visibility_rounded,
                                      color: Theme.of(context).colorScheme.primary,
                                    ),
                                  )
                                : LookIconButton(
                                    role: LookRole.primary,
                                    tooltip: context.localized.read(book.name),
                                    onTap: () => onPressed?.call(book),
                                    icon: const Icon(Icons.read_more_rounded),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
