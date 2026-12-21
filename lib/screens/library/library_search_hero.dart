import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/routes/library_pages.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';

/// A library's search, as one thing on two pages: the "Search Movies..." pill
/// on the Library tab's own page, and the search field at the top of the
/// library's page. As the library opens in place over the tab's page (see
/// `opensInPlace`), the pill moves up into the field and back again, so the
/// two pages read as one view changing.
///
/// [libraryId] null - a page of several libraries, or of none - has no pill to
/// come from: the child as it is.
class LibrarySearchHero extends StatelessWidget {
  const LibrarySearchHero({required this.libraryId, required this.label, required this.child, super.key});

  final String? libraryId;

  /// What the pill says in flight: the search's own words.
  final String label;
  final Widget child;

  static Object _tagFor(String libraryId) => 'library-search-$libraryId';

  @override
  Widget build(BuildContext context) {
    final id = libraryId;
    if (id == null) return child;
    // Motion turned off in the system: the pages only fade. A library shown
    // from another tab arrives whole, with the tab's page never seen, so no
    // pill comes up out of it either (see [libraryPagesArrivingStill]).
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return ValueListenableBuilder<Set<Key>>(
      valueListenable: libraryPagesArrivingStill,
      builder: (context, arriving, hero) => HeroMode(enabled: !still && arriving.isEmpty, child: hero!),
      child: Hero(
        tag: _tagFor(id),
        // A drawing of the pill rather than either end itself: the field is
        // a live text field, with a focus and a controller of its own, that
        // must not be built a second time for the flight.
        // In the words of the page it leaves: the library's page does not
        // know its own name until its first answer, and would say
        // "Search Libraries..." on the way in.
        flightShuttleBuilder: (flightContext, animation, direction, fromContext, toContext) =>
            _SearchPill(label: fromContext.findAncestorWidgetOfExactType<LibrarySearchHero>()?.label ?? label),
        child: child,
      ),
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final textTheme = Theme.of(context).textTheme;
    final content = Theme.of(context).colorScheme.onSurface;
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(color: chromeOverArtFill(context), borderRadius: look.radiusFor(LookRole.secondary)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            spacing: 10,
            children: [
              Icon(IconsaxPlusLinear.search_normal_1, size: 20, color: content),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: textTheme.bodyLarge?.copyWith(color: content),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
