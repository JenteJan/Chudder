import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/providers/items/remote_item_image_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/size_select.dart';
/// The widest the suggestions get: the field's own width up to this, so the
/// list lines up under the field rather than hanging off its start.
const double _suggestionsMaxWidth = 720;

/// The slot every suggestion's picture sits in, whatever its shape.
const Size _thumbSlot = Size(44, 52);

class SuggestionSearchBar extends ConsumerStatefulWidget {
  final String? title;
  final bool autoFocus;

  /// Fires to give the field the selection again after its first build. See
  /// [OutlinedTextField.focusTrigger].
  final Listenable? focusTrigger;
  final Duration debounceDuration;
  final SuggestionsController<ItemBaseModel>? suggestionsBoxController;
  final Function(String value)? onSubmited;
  final Function(String value)? onChanged;

  /// Told which item was chosen, and the tag its artwork was flying under, so
  /// whatever opens the item can be the far end of that flight.
  final Function(ItemBaseModel value, Object heroTag)? onItem;

  /// Takes the selection on to the results: up past the app's keyboard's
  /// suggestions, and when it closes. False when there are none.
  final bool Function()? onKeyboardUpToPage;

  /// The field's fill, for a field over artwork (see [SearchField.fillColor]).
  final Color? fillColor;
  const SuggestionSearchBar({
    this.title,
    this.autoFocus = false,
    this.focusTrigger,
    this.debounceDuration = const Duration(milliseconds: 250),
    this.suggestionsBoxController,
    this.onSubmited,
    this.onChanged,
    this.onItem,
    this.onKeyboardUpToPage,
    this.fillColor,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SearchBarState();
}

class _SearchBarState extends ConsumerState<SuggestionSearchBar> {
  late final SuggestionsController<ItemBaseModel> suggestionsBoxController =
      widget.suggestionsBoxController ?? SuggestionsController<ItemBaseModel>();
  final TextEditingController textEditingController = TextEditingController();
  bool isEmpty = true;
  final FocusNode focusNode = FocusNode();

  /// Whether the suggestions controller is ours to dispose, or the caller's.
  late final bool _ownsSuggestions = widget.suggestionsBoxController == null;

  /// The route's own animations, watched so the suggestions can be taken down
  /// before the page they are drawn over starts moving.
  Animation<double>? _routeAnimation;
  Animation<double>? _coveredAnimation;

  /// Which type-ahead this is: a new one, once the suggestions it showed are
  /// done with (see [_retireShutSuggestions]).
  int _typeAheadGeneration = 0;

  /// Whether the current type-ahead has shown its suggestions.
  bool _suggestionsShown = false;

  /// The field itself, carried over from one type-ahead to the next with its
  /// state - the text, the selection, the first-build focus already run.
  final GlobalKey _fieldKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    suggestionsBoxController.addListener(_retireShutSuggestions);
    focusNode.addListener(_retireShutSuggestions);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      textEditingController.text =
          ref.read(librarySearchProvider(widget.key!).select((value) => value.filters.searchQuery));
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

  /// Shut while the page is on the move.
  ///
  /// The suggestions are an overlay entry, and to place itself it asks this
  /// field where it is on screen - which walks up through the route's own slide
  /// transition. A page that is being popped, or covered by the page a
  /// suggestion just opened, has a transition that is no longer laid out, and
  /// the answer is an exception across the whole window instead of a page.
  void _onRouteMoved(AnimationStatus status) {
    if (status == AnimationStatus.forward || status == AnimationStatus.reverse) {
      suggestionsBoxController.close();
      _notifier.cancelLiveSearch();
    }
  }

  LibrarySearchNotifier get _notifier => ref.read(librarySearchProvider(widget.key!).notifier);

  /// Whether the page is the one on screen: a search typed live is not run
  /// for a page out of sight, under another or behind another tab.
  bool _shown() => mounted && ModalRoute.isCurrentOf(context) != false && TickerMode.valuesOf(context).enabled;

  /// Swaps the type-ahead for a new one once its suggestions are shut and
  /// the field has let go of the selection.
  ///
  /// The type-ahead draws its suggestions in an overlay that it never takes
  /// down again: shut, the list is empty, but the overlay stays, and it still
  /// works out where to sit - asking where the field is on screen - whenever
  /// the window's size changes. That went on with the search page out of
  /// sight, under a page opened from it or behind another tab, on every step
  /// of every window resize; and where an ancestor of the field was built
  /// anew in that frame (a page's transition, as the window crossed into the
  /// phone layout) the question threw. A type-ahead that has never opened has
  /// no overlay up, so the field goes on in a new one. Not while the field
  /// has the selection: a focused field opens its suggestions as it is built.
  void _retireShutSuggestions() {
    if (suggestionsBoxController.isOpen) {
      _suggestionsShown = true;
      return;
    }
    if (!_suggestionsShown || focusNode.hasFocus) return;
    // After the frame: this is heard while the box shuts, which can be in
    // the middle of a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_suggestionsShown || suggestionsBoxController.isOpen || focusNode.hasFocus) return;
      setState(() {
        _suggestionsShown = false;
        _typeAheadGeneration++;
      });
    });
  }

  @override
  void deactivate() {
    // Whatever is still open goes with the page - once the frame is built:
    // closing notifies the box's listeners, and doing that while the tree is
    // being torn down was a setState during build.
    final controller = suggestionsBoxController;
    if (controller.isOpen) {
      final owned = _ownsSuggestions;
      _closeAfterFrame = () {
        if (!owned || !_disposed) controller.close();
      };
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeAfterFrame?.call());
    }
    super.deactivate();
  }

  VoidCallback? _closeAfterFrame;
  bool _disposed = false;

  @override
  void activate() {
    super.activate();
    _closeAfterFrame = null;
  }

  @override
  void dispose() {
    suggestionsBoxController.removeListener(_retireShutSuggestions);
    focusNode.removeListener(_retireShutSuggestions);
    _routeAnimation?.removeStatusListener(_onRouteMoved);
    _coveredAnimation?.removeStatusListener(_onRouteMoved);
    textEditingController.dispose();
    focusNode.dispose();
    // Only the one we made; a caller that handed us theirs still holds it.
    if (_ownsSuggestions) suggestionsBoxController.dispose();
    _disposed = true;
    super.dispose();
  }

  /// One tag per suggestion, steady across the rebuilds this list does while
  /// it is being typed into. Unique within the list, and the posters behind
  /// it fly under keys of their own, so nothing collides.
  Object _heroTag(ItemBaseModel suggestion) => ValueKey('search-suggestion-${suggestion.id}');

  /// The suggestion's picture, in one slot for every shape, so the titles
  /// start in one column whether the art is a poster, a square or a still.
  Widget _thumb(ItemBaseModel suggestion, {Object? heroTag}) {
    final art = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: AspectRatio(
        // The artwork's own shape, fitted into the slot.
        aspectRatio: suggestion.type.imageAspectRatio,
        child: suggestion.images?.primary != null
            ? FladderImage(image: suggestion.images?.primary, fit: BoxFit.cover)
            : _RemoteThumbnail(item: suggestion),
      ),
    );
    return SizedBox(
      width: _thumbSlot.width,
      height: _thumbSlot.height,
      child: Center(child: heroTag == null ? art : Hero(tag: heroTag, child: art)),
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
      _ => [
          suggestion.type.label(context.localized),
          if (year != null) '$year',
        ].join(' · '),
    };
  }

  /// The pills over the app's keyboard. Before anything is typed, the recent
  /// searches, picked to search again; then what the search would open,
  /// picked to open it - typing its title in only to then pick it out of
  /// the results was two steps for one.
  Future<List<KeyboardSuggestion>> _keyboardSuggestions(String query) async {
    if (widget.key == null) return const [];
    if (query.trim().isEmpty) {
      final recent = ref.read(userProvider)?.searchQueryHistory ?? const <String>[];
      return [for (final text in recent.reversed.take(5)) KeyboardSuggestion(text)];
    }
    // Only once the keys stop: a word spelled out on a remote was a full
    // search per letter. An answer overtaken like this is dropped by the
    // keyboard, which only shows one for the text it still has.
    await Future<void>.delayed(widget.debounceDuration);
    if (!mounted || textEditingController.text != query) return const [];
    // Three where the screen is short - a television at its usual 960 x 540 -
    // so the keys keep their room.
    // The size now, not subscribed to: from a callback, sizeOf left the field
    // built again on every step of every window resize after it.
    final limit = mediaSizeNow(context).height >= 800 ? 5 : 3;
    final items = await ref.read(librarySearchProvider(widget.key!).notifier).fetchSuggestions(query, limit: limit);
    if (!mounted) return const [];
    return [
      for (final item in items)
        KeyboardSuggestion(item.name, subtitle: _subtitle(context, item), leading: _thumb(item), value: item),
    ];
  }

  void _submit(String value) {
    widget.onSubmited?.call(value);
    suggestionsBoxController.close();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(librarySearchProvider(widget.key!).select((value) => value.filters.searchQuery), (previous, next) {
      if (textEditingController.text != next) {
        setState(() {
          textEditingController.text = next;
        });
      }
    });
    // No backing of its own: the field is the look's surface. A square
    // surfaceContainerLow slab sat behind the pill, the one opaque block in
    // glass's search row.
    // The panel's limit in steps of forty pixels, so a window being resized
    // builds the field again only now and then rather than on every step.
    return MediaSizeSelect<double>(
      select: (size) => ((size.height * 0.6) / 40).floorToDouble() * 40,
      builder: (context, panelMaxHeight) => _field(context, panelMaxHeight),
    );
  }

  Widget _field(BuildContext context, double panelMaxHeight) {
    return TypeAheadField<ItemBaseModel>(
        key: ValueKey(_typeAheadGeneration),
        // It was held in a Debouncer nothing ever called, so every keystroke
        // went straight to the server on the field's own default.
        debounceDuration: widget.debounceDuration,
        controller: textEditingController,
        focusNode: focusNode,
        hideOnEmpty: isEmpty,
        emptyBuilder: (context) => Padding(
          padding: const EdgeInsets.all(8.0),
          child: Text(
            "${context.localized.noSuggestionsFound}...",
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        suggestionsController: suggestionsBoxController,
        // Never further down than most of the window, scrolling inside
        // itself: it ran on to the window's bottom edge, with no end to it.
        constraints: BoxConstraints(maxHeight: panelMaxHeight),
        // The look's own floating surface - glass's frosted pane and hairline,
        // spotlight's container, classic's raised one - at the field's start
        // and no wider than a list of titles needs: it spanned the whole
        // field, thirteen hundred pixels of one flat slab on a desktop.
        decorationBuilder: (context, child) => ListenableBuilder(
          listenable: suggestionsBoxController,
          builder: (context, _) {
            // Nothing asked yet (the field just took focus, or was cleared):
            // no panel at all,
            // or its rim and padding were drawn as a sliver under the field.
            final found = suggestionsBoxController.suggestions;
            final nothing = !suggestionsBoxController.isOpen ||
                !suggestionsBoxController.isLoading &&
                !suggestionsBoxController.hasError &&
                (found == null || (found.isEmpty && isEmpty));
            if (nothing) return child;
            final panel = LayoutBuilder(
              builder: (context, constraints) => Align(
                alignment: AlignmentDirectional.topStart,
                heightFactor: 1,
                child: SizedBox(
                  // As wide as the field it drops from, up to a column of
                  // titles: it shrank to its longest title, a 430 px list
                  // under a 940 px field.
                  width: constraints.maxWidth.clamp(0.0, _suggestionsMaxWidth),
                  // Frosted in glass, like its dialogs: the grid under it is
                  // still, so the blur is drawn once, not every frame.
                  child: LookPanel(
                    radius: BorderRadius.circular(20),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: child,
                  ),
                ),
              ),
            );
            // Glass frosts what is behind its panel; the opaque panels of the
            // other looks dim the page below the field instead, so the list
            // reads as the one thing in front, as far as a dialog dims it.
            if (ButtonLookData.of(context).look == ButtonLook.glass) return panel;
            return _DimBelow(color: ModalScrim.base(context), child: panel);
          },
        ),
        // The type-ahead binds Enter to "pick the highlighted suggestion" while
        // its box is open, and swallows it with nothing highlighted. In a
        // browser the swallowed key never reached the field: a search could
        // not be submitted, and the grid kept showing everything. Enter with
        // nothing highlighted submits here, before the type-ahead sees it. A
        // remote's select key is the field's own (it opens the keyboard).
        builder: (context, controller, focusNode) => KeyedSubtree(
          key: _fieldKey,
          child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            // Up and down walk the suggestions while there are some. With
            // none - an empty field opens an empty box - the type-ahead
            // still took them, and arrow keys never got out of the field:
            // they leave it then, as from any one-line field.
            final vertical =
                event.logicalKey == LogicalKeyboardKey.arrowDown || event.logicalKey == LogicalKeyboardKey.arrowUp;
            if (vertical &&
                suggestionsBoxController.isOpen &&
                (suggestionsBoxController.suggestions?.isEmpty ?? true) &&
                AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) {
              final field = FocusManager.instance.primaryFocus?.context;
              if (event is KeyDownEvent && field != null) {
                suggestionsBoxController.close();
                Actions.maybeInvoke(
                  field,
                  ExtendSelectionVerticallyToAdjacentLineIntent(
                    forward: event.logicalKey == LogicalKeyboardKey.arrowDown,
                    collapseSelection: true,
                  ),
                );
              }
              return KeyEventResult.handled;
            }
            // Up and down from the field's box - a remote's stop, with no
            // caret in the text - are the page's while the list is shut. The
            // type-ahead takes them for its list until its controller first
            // changes, and every type-ahead here is a new one once the last
            // has shut (see [_retireShutSuggestions]): the first press on
            // opening the tab, and again after the app's keyboard closed,
            // highlighted a line in a list nobody could see and moved nothing.
            if (vertical && !suggestionsBoxController.isOpen && !focusNode.hasFocus) {
              final box = FocusManager.instance.primaryFocus?.context;
              if (event is! KeyUpEvent && box != null) {
                Actions.maybeInvoke(
                  box,
                  DirectionalFocusIntent(
                    event.logicalKey == LogicalKeyboardKey.arrowDown ? TraversalDirection.down : TraversalDirection.up,
                  ),
                );
              }
              return KeyEventResult.handled;
            }
            final enter =
                event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter;
            if (!enter || AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) return KeyEventResult.ignored;
            if (suggestionsBoxController.highlighted != null) return KeyEventResult.ignored;
            if (event is KeyDownEvent) _submit(controller.text);
            return KeyEventResult.handled;
          },
          // A press anywhere but the field and its list closes the list: a
          // click beside it on a desktop, and on a phone the finger that
          // starts scrolling the results under it. The field kept its focus
          // there - a touch outside a text field does not take it away on a
          // phone - so the list stayed over the page being scrolled. The
          // list is in the field's own tap region, so picking from it is no
          // press outside.
          child: TextFieldTapRegion(
          onTapOutside: (_) {
            if (!suggestionsBoxController.isOpen && !focusNode.hasFocus) return;
            suggestionsBoxController.close();
            focusNode.unfocus();
          },
          child: SearchField(
            focusNode: focusNode,
            autoFocus: widget.autoFocus,
            focusTrigger: widget.focusTrigger,
            controller: controller,
            hint: widget.title,
            contentPadding: const EdgeInsets.only(top: 13),
            onSubmitted: _submit,
            onChanged: (value) {
              setState(() {
                isEmpty = value.isEmpty;
              });
              // The results follow the typing, from any keyboard.
              _notifier.searchAsTyped(value, stillShown: _shown);
            },
            onCleared: () {
              widget.onSubmited?.call('');
              suggestionsBoxController.close();
              setState(() => isEmpty = true);
            },
            keyboardSuggestions: _keyboardSuggestions,
            onKeyboardPick: (picked) {
              if (picked.value case final ItemBaseModel item) item.navigateTo(context);
            },
            onKeyboardUpToPage: widget.onKeyboardUpToPage,
            fillColor: widget.fillColor,
          ),
          ),
          ),
        ),
        loadingBuilder: (context) => const SizedBox(
          height: 50,
          child: Center(child: LookSpinner()),
        ),
        // Every way of picking one - a tap, or Enter on the one the arrow
        // keys highlighted - opens it. Enter used to only close the list.
        onSelected: (suggestion) {
          suggestionsBoxController.close();
          final heroTag = _heroTag(suggestion);
          if (widget.onItem != null) {
            widget.onItem?.call(suggestion, heroTag);
          } else {
            // Through the route rather than straight to the widget: the page
            // reads the tag it is meant to be flying from off the route, and
            // pushed by hand it would never be told.
            suggestion.navigateTo(context, tag: heroTag);
          }
        },
        itemBuilder: (context, suggestion) {
          final heroTag = _heroTag(suggestion);
          // The look's row, at the measure every picker row has.
          return Padding(
            padding: LookRowMetrics.inset,
            child: LookButton(
              role: LookRole.row,
              height: null,
              padding: LookRowMetrics.padding,
              // The arrow keys' pick wears the look's selected fill.
              selected: suggestionsBoxController.highlightedSuggestion == suggestion,
              onTap: () => suggestionsBoxController.select(suggestion),
              child: Row(
                spacing: LookRowMetrics.gap,
                children: [
                  _thumb(suggestion, heroTag: heroTag),
                  Expanded(
                    child: LookRowText(
                      title: suggestion.name,
                      subtitle: _subtitle(context, suggestion),
                      subtitleLines: 1,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
        suggestionsCallback: (pattern) async {
          if (pattern.isEmpty) return [];
          if (widget.key != null) {
            return (await ref.read(librarySearchProvider(widget.key!).notifier).fetchSuggestions(pattern));
          }
          return [];
        },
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
      child: Icon(
        item.type.icon,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
      ),
    );

    // Only where there is nothing to lose: each of these is a request, and
    // everything else in a result list already has a poster.
    if (item.jellyType != BaseItemKind.studio) return fallback;

    return ref.watch(remoteItemImageProvider(item.id)).maybeWhen(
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

/// Dims everything from its own top edge down, across the whole window, and
/// draws [child] over that: the page under an opaque suggestions panel, with
/// the field above it left as it is. A paint only - nothing is laid out or
/// hit outside the panel - drawn in the panel's own overlay, which clips it
/// to the window.
class _DimBelow extends SingleChildRenderObjectWidget {
  const _DimBelow({required this.color, required super.child});

  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDimBelow(color);

  @override
  void updateRenderObject(BuildContext context, _RenderDimBelow renderObject) => renderObject.color = color;
}

class _RenderDimBelow extends RenderProxyBox {
  _RenderDimBelow(this._color);

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.canvas.drawRect(Rect.fromLTWH(offset.dx - 10000, offset.dy, 20000, 10000), Paint()..color = _color);
    super.paint(context, offset);
  }
}
