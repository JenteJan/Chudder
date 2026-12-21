import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/providers/items/remote_item_image_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/widgets/shared/size_select.dart';

/// The slot every keyboard suggestion's picture sits in, whatever its shape.
const Size _thumbSlot = Size(44, 52);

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
  const SuggestionSearchBar({
    this.title,
    this.autoFocus = false,
    this.focusTrigger,
    this.onSubmited,
    this.onKeyboardUpToPage,
    this.fillColor,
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
  /// searches, picked to search again; then the first of the titles the
  /// results show for what is typed, picked to open it - typing its title in
  /// only to then pick it out of the results was two steps for one.
  ///
  /// The results' own titles, once they are in (see
  /// [LibrarySearchNotifier.resultsFor]): no search of their own. An answer
  /// overtaken by more typing is dropped by the keyboard, which only shows
  /// one for the text it still has.
  Future<List<KeyboardSuggestion>> _keyboardSuggestions(String query) async {
    if (widget.key == null) return const [];
    if (query.trim().isEmpty) {
      final recent = ref.read(userProvider)?.searchQueryHistory ?? const <String>[];
      return [for (final text in recent.reversed.take(5)) KeyboardSuggestion(text)];
    }
    final results = await _notifier.resultsFor(query);
    if (!mounted || textEditingController.text != query) return const [];
    // Three where the screen is short - a television at its usual 960 x 540 -
    // so the keys keep their room.
    // The size now, not subscribed to: from a callback, sizeOf left the field
    // built again on every step of every window resize after it.
    final limit = mediaSizeNow(context).height >= 800 ? 5 : 3;
    return [
      for (final item in results.take(limit))
        KeyboardSuggestion(item.name, subtitle: _subtitle(context, item), leading: _thumb(item), value: item),
    ];
  }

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
          if (picked.value case final ItemBaseModel item) item.navigateTo(context);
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
