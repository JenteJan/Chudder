import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import 'package:cached_network_image/cached_network_image.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/items/remote_item_image_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/search_extras_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_card.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/search_relevance.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/widgets/shared/size_select.dart';

/// The slot every keyboard suggestion's picture sits in, whatever its shape.
const Size _thumbSlot = Size(44, 52);

/// A keyboard suggestion before it is ranked: what it stands for - a title, a
/// [Person], a studio or a Discover poster - and how the ranking reads it.
typedef _Pill = ({Object value, SearchCandidate candidate});

/// The search field over a library or search page.
///
/// It has no list of its own: what is typed goes to the page's results - the
/// grid of titles and the rows under it (people, Discover) - once typing
/// pauses (see [LibrarySearchNotifier.searchAsTyped]). It had a drop-down of
/// suggestions, which asked the server again for the same search and covered
/// the results it duplicated.
class SuggestionSearchBar extends ConsumerStatefulWidget {
  final String? title;
  final bool autoFocus;

  /// Fires to give the field the selection again after its first build. See
  /// [OutlinedTextField.focusTrigger].
  final Listenable? focusTrigger;
  final Function(String value)? onSubmited;

  /// Takes the selection on to the results: up past the app's keyboard's
  /// suggestions, and when it closes. False when there are none.
  final bool Function()? onKeyboardUpToPage;

  /// The field's fill, for a field over artwork (see [SearchField.fillColor]).
  final Color? fillColor;

  /// The rows the page has under its titles, which the keyboard's
  /// suggestions draw on too (see [SearchKindScope]).
  final SearchKindScope scope;
  const SuggestionSearchBar({
    this.title,
    this.autoFocus = false,
    this.focusTrigger,
    this.onSubmited,
    this.onKeyboardUpToPage,
    this.fillColor,
    this.scope = (people: false, studios: false, labels: false, discover: false),
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SearchBarState();
}

class _SearchBarState extends ConsumerState<SuggestionSearchBar> {
  final TextEditingController textEditingController = TextEditingController();
  final FocusNode focusNode = FocusNode();

  /// The route's own animations, watched so a search typed live is not run
  /// for a page that has started moving out of sight.
  Animation<double>? _routeAnimation;
  Animation<double>? _coveredAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      textEditingController.text = ref.read(
        librarySearchProvider(widget.key!).select((value) => value.filters.searchQuery),
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    final covered = route?.secondaryAnimation;

    if (!identical(animation, _routeAnimation)) {
      _routeAnimation?.removeStatusListener(_onRouteMoved);
      _routeAnimation = animation;
      animation?.addStatusListener(_onRouteMoved);
    }
    if (!identical(covered, _coveredAnimation)) {
      _coveredAnimation?.removeStatusListener(_onRouteMoved);
      _coveredAnimation = covered;
      covered?.addStatusListener(_onRouteMoved);
    }
  }

  /// A page being popped, or covered by one opened from it, runs no search
  /// typed just before.
  void _onRouteMoved(AnimationStatus status) {
    if (status.isAnimating) _notifier.cancelLiveSearch();
  }

  LibrarySearchNotifier get _notifier => ref.read(librarySearchProvider(widget.key!).notifier);

  /// Whether the page is the one on screen: a search typed live is not run
  /// for a page out of sight, under another or behind another tab.
  bool _shown() => mounted && ModalRoute.isCurrentOf(context) != false && TickerMode.valuesOf(context).enabled;

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteMoved);
    _coveredAnimation?.removeStatusListener(_onRouteMoved);
    textEditingController.dispose();
    focusNode.dispose();
    super.dispose();
  }

  /// The suggestion's picture, in one slot for every shape, so the titles
  /// start in one column whether the art is a poster, a square or a still.
  Widget _thumb(ItemBaseModel suggestion) {
    return SizedBox(
      width: _thumbSlot.width,
      height: _thumbSlot.height,
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: AspectRatio(
            // The artwork's own shape, fitted into the slot.
            aspectRatio: suggestion.type.imageAspectRatio,
            child: suggestion.images?.primary != null
                ? FladderImage(image: suggestion.images?.primary, fit: BoxFit.cover)
                : _RemoteThumbnail(item: suggestion),
          ),
        ),
      ),
    );
  }

  /// What a suggestion is, under its title. An episode by its show and
  /// number: ten of them read "Episode · 2022" with nothing to tell them apart.
  String _subtitle(BuildContext context, ItemBaseModel suggestion) {
    final year = suggestion.overview.yearAired;
    return switch (suggestion) {
      EpisodeModel episode => [
        if (episode.seriesName?.isNotEmpty == true) episode.seriesName!,
        episode.seasonEpisodeLabel(context.localized),
      ].join(' · '),
      _ => [suggestion.type.label(context.localized), if (year != null) '$year'].join(' · '),
    };
  }

  /// The pills over the app's keyboard. Before anything is typed, the recent
  /// searches, picked to search again; then the likeliest of what the
  /// results show for what is typed, picked to open it - typing its title in
  /// only to then pick it out of the results was two steps for one.
  ///
  /// Drawn from the page's own answer, once it is in (see
  /// [LibrarySearchNotifier.resultsFor]), and never a search of their own:
  /// the titles, and the people and studios of the rows under them - or, with
  /// the search for one kind, that kind's grid. Ranked by
  /// [rankByLikelihood]: a person whose name starts with what is typed comes
  /// before titles that only hold it. An answer overtaken by more typing is
  /// dropped by the keyboard, which only shows one for the text it still has.
  Future<List<KeyboardSuggestion>> _keyboardSuggestions(String query) async {
    if (widget.key == null) return const [];
    if (query.trim().isEmpty) {
      final recent = ref.read(userProvider)?.searchQueryHistory ?? const <String>[];
      return [for (final text in recent.reversed.take(5)) KeyboardSuggestion(text)];
    }
    final titles = await _notifier.resultsFor(query);
    if (!mounted || textEditingController.text != query) return const [];
    final page = ref.read(librarySearchProvider(widget.key!));
    final pills = await _pills(page.filters.searchQuery, page.searchKind, titles);
    if (!mounted || textEditingController.text != query) return const [];
    // Three where the screen is short - a television at its usual 960 x 540 -
    // so the keys keep their room.
    // The size now, not subscribed to: from a callback, sizeOf left the field
    // built again on every step of every window resize after it.
    final limit = mediaSizeNow(context).height >= 800 ? 5 : 3;
    return [
      for (final pill in rankByLikelihood(pills, query, (pill) => pill.candidate).take(limit)) _suggestion(pill.value),
    ];
  }

  /// What the page shows for [search] (its own words, as its rows ask with
  /// them, so their answers are shared rather than asked for again), as pills
  /// to rank.
  Future<List<_Pill>> _pills(String search, SearchKind kind, List<ItemBaseModel> titles) async {
    _Pill item(ItemBaseModel item) => (value: item, candidate: SearchCandidate.of(item));
    _Pill person(Person person) =>
        (value: person, candidate: SearchCandidate(name: person.name, type: FladderItemType.person));
    final scope = widget.scope;
    final pills = <_Pill>[if (kind.showsTitles) ...titles.map(item)];
    if (kind == SearchKind.all && (scope.people || scope.studios)) {
      final extras = await _shared(searchExtrasProvider((query: search, studios: scope.studios)).future);
      if (extras != null) {
        if (scope.people) pills.addAll(extras.people.map(person));
        if (scope.studios) pills.addAll(extras.studios.map(item));
      }
    }
    if (kind.ownGrid && kind != SearchKind.labels) {
      final results = await _kindResults((kind: kind, query: search));
      pills.addAll([
        ...results.people.map(person),
        ...results.studios.map(item),
        for (final poster in results.discover)
          (
            value: poster,
            candidate: SearchCandidate(
              name: poster.title,
              type: poster.type == SeerrMediaType.tvshow ? FladderItemType.series : FladderItemType.movie,
            ),
          ),
      ]);
    }
    return pills;
  }

  /// [answer]'s value, held for while it is waited on: the same answer as
  /// the row on the page that watches it, not a request of its own. Null
  /// when it fails or takes too long.
  Future<T?> _shared<T>(ProviderListenable<Future<T>> answer) async {
    final subscription = ProviderScope.containerOf(context, listen: false).listen(answer, (_, _) {});
    try {
      return await subscription.read().timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    } finally {
      subscription.close();
    }
  }

  /// The grid of a search for one kind, once its first answer is in.
  Future<SearchKindResults> _kindResults(SearchKindQuery search) async {
    final arrived = Completer<SearchKindResults>();
    final subscription = ProviderScope.containerOf(context, listen: false).listen(
      searchKindResultsProvider(search),
      (_, next) {
        if (next.loaded && !arrived.isCompleted) arrived.complete(next);
      },
      fireImmediately: true,
    );
    try {
      return await arrived.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      return const SearchKindResults();
    } finally {
      subscription.close();
    }
  }

  KeyboardSuggestion _suggestion(Object value) => switch (value) {
        final Person person => KeyboardSuggestion(
            person.name,
            subtitle: FladderItemType.person.label(context.localized),
            leading: _personThumb(person),
            value: person,
          ),
        final SeerrDashboardPosterModel poster => KeyboardSuggestion(
            poster.title,
            subtitle: [context.localized.discover, if (poster.releaseYear?.isNotEmpty == true) poster.releaseYear!]
                .join(' · '),
            leading: SizedBox.fromSize(
              size: _thumbSlot,
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: AspectRatio(
                    aspectRatio: FladderItemType.movie.imageAspectRatio,
                    child: FladderImage(image: poster.images.primary, fit: BoxFit.cover),
                  ),
                ),
              ),
            ),
            value: poster,
          ),
        final ItemBaseModel item => KeyboardSuggestion(
            item.name,
            subtitle: item.isStudio ? context.localized.studio(1) : _subtitle(context, item),
            leading: _thumb(item),
            value: item,
          ),
        _ => KeyboardSuggestion('$value'),
      };

  /// A person's face, round as everywhere else.
  Widget _personThumb(Person person) => SizedBox.fromSize(
        size: _thumbSlot,
        child: Center(
          child: ClipOval(
            child: SizedBox.square(
              dimension: _thumbSlot.width,
              child: person.image != null
                  ? FladderImage(image: person.image, fit: BoxFit.cover)
                  : ColoredBox(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: Icon(FladderItemType.person.icon),
                    ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    ref.listen(librarySearchProvider(widget.key!).select((value) => value.filters.searchQuery), (previous, next) {
      // The field's own words are left alone when the search only caught up
      // with them (typed live, trimmed).
      if (textEditingController.text.trim() != next.trim()) {
        setState(() {
          textEditingController.text = next;
        });
      }
    });
    // No backing of its own: the field is the look's surface.
    // A press anywhere but the field lets go of it: a click beside it on a
    // desktop, and on a phone the finger that starts scrolling the results,
    // which the keyboard would otherwise keep covering.
    return TextFieldTapRegion(
      onTapOutside: (_) {
        if (focusNode.hasFocus) focusNode.unfocus();
      },
      child: SearchField(
        focusNode: focusNode,
        autoFocus: widget.autoFocus,
        focusTrigger: widget.focusTrigger,
        controller: textEditingController,
        hint: widget.title,
        contentPadding: const EdgeInsets.only(top: 13),
        onSubmitted: (value) => widget.onSubmited?.call(value),
        onChanged: (value) {
          // The results follow the typing, from any keyboard.
          _notifier.searchAsTyped(value, stillShown: _shown);
        },
        onCleared: () => widget.onSubmited?.call(''),
        keyboardSuggestions: _keyboardSuggestions,
        onKeyboardPick: (picked) {
          switch (picked.value) {
            case final ItemBaseModel item:
              item.navigateTo(context);
            case final Person person:
              openPerson(context, person);
            case final SeerrDashboardPosterModel poster:
              openSeerrPoster(context, poster);
          }
        },
        onKeyboardUpToPage: widget.onKeyboardUpToPage,
        fillColor: widget.fillColor,
      ),
    );
  }
}

/// The thumbnail for an item the library has no picture of — a studio, in
/// practice. It asks the server what its own metadata providers can see, and
/// falls back to the type's icon, which at least says what kind of thing this
/// is rather than looking like an image that failed to load.
class _RemoteThumbnail extends ConsumerWidget {
  const _RemoteThumbnail({required this.item});

  final ItemBaseModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(item.type.icon, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5)),
    );

    // Only where there is nothing to lose: each of these is a request, and
    // everything else in a result list already has a poster.
    if (item.jellyType != BaseItemKind.studio) return fallback;

    return ref
        .watch(remoteItemImageProvider(item.id))
        .maybeWhen(
          data: (url) => url == null
              ? fallback
              : CachedNetworkImage(
                  imageUrl: url,
                  cacheManager: CustomCacheManager.instance,
                  fit: BoxFit.contain,
                  errorWidget: (context, url, error) => fallback,
                ),
          orElse: () => fallback,
        );
  }
}
