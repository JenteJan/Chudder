import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider;
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/arrange/arrange_preview.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/screens/arrange/bar_editor.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_continue.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_dashboard.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// Which rows are on Home and in what order, the same of each library's page
/// - [library] is the one it opens on - and, on [bar], what is in the bar of
/// this kind of device.
///
/// A finger drags a row by its handle, or taps it for the same as a menu; a
/// mouse has the steps beside it as well; a remote picks a row up with OK,
/// moves it and puts it down.
@RoutePage()
class ArrangeScreen extends ConsumerStatefulWidget {
  const ArrangeScreen({@QueryParam() this.bar = false, @QueryParam() this.library, super.key});

  final bool bar;
  final String? library;

  @override
  ConsumerState<ArrangeScreen> createState() => _ArrangeScreenState();
}

class _ArrangeScreenState extends ConsumerState<ArrangeScreen> {
  late _Part _part = widget.bar
      ? _Part.bar
      : widget.library != null
      ? _Part.library
      : _Part.home;

  bool get _bar => _part == _Part.bar;

  /// The library picked here: until then the one the Library tab is on.
  late String? _picked = widget.library?.nullIfEmpty;

  /// The library whose page is arranged, or null for Home and the bar.
  ViewModel? get _view {
    if (_part != _Part.library) return null;
    final views = ref.read(arrangedLibrariesProvider);
    final id = _picked ?? ref.read(libraryScreenProvider).selectedViewModel?.id;
    return views.where((view) => view.id == id).firstOrNull ?? views.firstOrNull;
  }

  /// The row a remote has picked up, and where everything stands meanwhile:
  /// kept only once it is put down.
  String? _moving;
  List<Placed>? _draft;

  final Map<String, FocusNode> _nodes = {};

  /// The rows as they were made last, with what that went by. One that would
  /// be the same is not built again: a step of a row being moved is two rows
  /// changing places. What they do goes by [_loose], where all stand now.
  final Map<String, (Object, _ArrangeRow)> _rows = {};
  List<List<String>> _loose = const [];

  List<String> _groupOf(String key) => _loose.where((group) => group.contains(key)).firstOrNull ?? const [];

  FocusNode _node(String key) => _nodes.putIfAbsent(key, () => FocusNode(debugLabel: 'arrange $key'));

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  bool get _television => ref.read(televisionProvider);
  Arrangement get _arrangement => ref.read(arrangementProvider);

  ProviderListenable<List<Placed>> _source(BarKind kind) => switch (_view?.libraryKey) {
    final library? => libraryRowsProvider(library),
    null => _bar ? barArrangementProvider(kind) : homeArrangementProvider(_television),
  };

  List<Placed> _places(BarKind kind) => ref.read(_source(kind));

  void _keep(List<Placed> places) {
    if (_view case final view?) {
      _arrangement.setLibrary(view.libraryKey, places);
    } else if (_bar) {
      _arrangement.setBar(barKindOf(context), places);
    } else {
      _arrangement.setHome(places, television: _television);
    }
  }

  /// [group] is what the row moves among, [to] its new place there.
  void _move(List<String> group, int from, int to) {
    if (from == to || to < 0 || to >= group.length) return;
    final order = group.moved(from, to);
    _say(group[from], to, group.length);
    if (_moving != null) {
      setState(() => _draft = _draft!.inOrder(order));
      _follow(group[from]);
    } else {
      _keep(_places(barKindOf(context)).inOrder(order));
    }
  }

  /// Tells a screen reader where a row is now.
  void _say(String key, int at, int of) {
    if (!SemanticsBinding.instance.semanticsEnabled) return;
    final name = placedLook(context, ref.read, key, home: !_bar)?.name;
    if (name == null) return;
    SemanticsService.sendAnnouncement(
      View.of(context),
      context.localized.arrangePlace(name, at + 1, of),
      Directionality.of(context),
    ).ignore();
  }

  /// The selection stays with a row that is somewhere else now.
  void _follow(String key) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) return;
    final node = _node(key);
    if (!node.hasFocus) node.requestFocus();
    node.context?.ensureVisible();
  });

  void _pickUp(String key) {
    setState(() {
      _moving = key;
      _draft = _places(barKindOf(context));
    });
    _follow(key);
  }

  void _putDown({bool cancel = false}) {
    final key = _moving, draft = _draft;
    if (key == null || draft == null) return;
    setState(() {
      _moving = null;
      _draft = null;
    });
    if (!cancel) _keep(draft);
    _follow(key);
  }

  Future<void> _show(String key, bool shown) async {
    if (_view case final view?) {
      putOnLibrary(context, view.libraryKey, key, shown, say: false);
    } else {
      await (_bar ? putInBar(context, key, shown, say: false) : putOnHome(context, key, shown, say: false));
    }
    if (mounted) _follow(key);
  }

  void _switch(_Part part, {String? library}) {
    _putDown(cancel: true);
    setState(() {
      _part = part;
      _picked = library ?? _picked;
    });
  }

  /// Every library's page as the one shown.
  void _spread(ViewModel view) {
    final undo = _arrangement.keepLibraries();
    _arrangement.spreadLibrary(view.libraryKey);
    sayArranged(ActionSite.of(context), context.localized.arrangeForAllDone, undo);
  }

  Future<void> _reset() async {
    final site = ActionSite.of(context);
    final l10n = context.localized;
    final kind = barKindOf(context);
    final television = _television;
    final view = _view;
    final sure = await showLookConfirm(
      context,
      title: '${l10n.arrangeReset}?',
      message: view != null
          ? l10n.arrangeResetPage(view.name)
          : _bar
          ? l10n.arrangeResetBar
          : l10n.arrangeResetHome,
      confirmLabel: l10n.arrangeReset,
    );
    if (!sure || !mounted) return;
    final undo = view != null
        ? _arrangement.keepLibrary(view.libraryKey)
        : _bar
        ? _arrangement.keepBar(kind)
        : _arrangement.keepHome(television: television);
    if (view != null) {
      _arrangement.resetLibrary(view.libraryKey);
    } else {
      _bar ? _arrangement.resetBar(kind) : _arrangement.resetHome(television: television);
    }
    sayArranged(site, l10n.arrangeResetDone, undo);
  }

  /// Everything there is to do with a row, for a tap or a long press.
  void _options(BuildContext context, String key, String name, List<String> group, bool shown) {
    final l10n = context.localized;
    final kind = barKindOf(context);
    final phoneBar = _bar && kind == BarKind.phone;
    final at = group.indexOf(key);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    showItemActions(
      context,
      [
        if (shown && remote && group.length > 1)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.arrow_3),
            label: Text(l10n.arrangeMove),
            action: () => _pickUp(key),
          ),
        if (shown && at > 0)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.arrow_up),
            label: Text(_bar ? l10n.arrangeToFront : l10n.arrangeToTop),
            action: () => _move(group, at, 0),
          ),
        if (shown && !remote && at > 0)
          ItemActionButton(
            icon: Icon(phoneBar ? IconsaxPlusLinear.arrow_left_1 : IconsaxPlusLinear.arrow_up_1),
            label: Text(phoneBar ? l10n.arrangeMoveLeft : l10n.arrangeMoveUp),
            action: () => _move(group, at, at - 1),
          ),
        if (shown && !remote && at >= 0 && at < group.length - 1)
          ItemActionButton(
            icon: Icon(phoneBar ? IconsaxPlusLinear.arrow_right_3 : IconsaxPlusLinear.arrow_down),
            label: Text(phoneBar ? l10n.arrangeMoveRight : l10n.arrangeMoveDown),
            action: () => _move(group, at, at + 1),
          ),
        if (!_bar || canLeaveBar(key))
          ItemActionButton(
            icon: Icon(shown ? IconsaxPlusLinear.minus_cirlce : IconsaxPlusLinear.add_circle),
            label: Text(_toggleText(l10n, kind, shown)),
            action: () => _show(key, !shown),
          ),
        if (key.startsWith(HomeRowKeys.label)) editLabelAction(this.context, ref.read, key),
      ],
      useIcons: true,
      title: shown && at >= 0 ? l10n.arrangePlace(name, at + 1, group.length) : name,
    );
  }

  String _toggleText(AppLocalizations l10n, BarKind kind, bool shown) =>
      switch ((_part, kind == BarKind.phone, shown)) {
        (_Part.home, _, true) => l10n.arrangeOffHome,
        (_Part.home, _, false) => l10n.arrangePutOnHome,
        (_Part.library, _, true) => l10n.arrangeOffPage,
        (_Part.library, _, false) => l10n.arrangePutOnPage,
        (_Part.bar, true, true) => l10n.arrangeOutOfBar,
        (_Part.bar, true, false) => l10n.arrangePutInBar,
        (_Part.bar, false, true) => l10n.removeFromSideBar,
        (_Part.bar, false, false) => l10n.addToSideBar,
      };

  KeyEventResult _onKey(List<List<String>> groups, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = _moving;
    if (key == null) return _onAlt(groups, event);
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowRight => 0,
      _ => null,
    };
    if (by == null) return KeyEventResult.ignored;
    final group = groups.where((group) => group.contains(key)).firstOrNull;
    if (by != 0 && group != null) _move(group, group.indexOf(key), group.indexOf(key) + by);
    return KeyEventResult.handled;
  }

  /// On a keyboard Alt and an arrow move the row that is selected.
  KeyEventResult _onAlt(List<List<String>> groups, KeyEvent event) {
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (by == 0 || !HardwareKeyboard.instance.isAltPressed) return KeyEventResult.ignored;
    for (final group in groups) {
      final at = group.indexWhere((key) => _nodes[key]?.hasFocus ?? false);
      if (at == -1) continue;
      _move(group, at, at + by);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _node(group[at]).requestFocus();
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final theme = Theme.of(context);
    final kind = barKindOf(context);
    final phone = kind == BarKind.phone;
    final television = ref.watch(televisionProvider);
    final apart = ref.watch(homeSettingsProvider.select((settings) => settings.televisionApart));
    final libraries = ref.watch(arrangedLibrariesProvider);
    final view = _view;
    final home = _part == _Part.home || (_part == _Part.library && view == null);
    final List<Placed> places = _draft ?? ref.watch(_source(kind));
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final wide = MediaQuery.sizeOf(context).width - AdaptiveLayout.of(context).sideBarWidth >= 840;

    // The banner that shows what there is to carry on with is that row, and
    // stands on top: see the dashboard's own.
    final locked = _bar
        ? HomeTabs.dashboard.name
        : home && ref.watch(homeSettingsProvider.select(_continueIsBanner))
        ? HomeRowKeys.carryOn
        : null;

    final shown = [
      for (final place in places)
        if (place.shown) place.key,
    ];
    final hidden = [
      // Labels first: they are what is new to put there.
      for (final labels in const [true, false])
        for (final place in places)
          if (!place.shown && place.key != locked && place.key.startsWith(HomeRowKeys.label) == labels) place.key,
    ];
    final groups = <(String, List<String>)>[
      if (!_bar)
        (home ? l10n.arrangeOnHome : l10n.arrangeOnPage, shown)
      else if (phone)
        (l10n.arrangeInBar(shown.length, kPhoneBarEntries), shown)
      else ...[
        (l10n.arrangeTabs, shown.where((key) => !BarKeys.underTabs(key)).toList()),
        (l10n.arrangeLibrariesLabels, shown.where(BarKeys.underTabs).toList()),
      ],
    ];
    final loose = [for (final (_, keys) in groups) keys.where((key) => key != locked).toList()];

    _loose = loose;
    Widget row(String key, List<String> group, int index, {bool shown = true}) {
      final autofocus = remote && shown && index == 0 && identical(group, loose.first);
      final toggleText = _toggleText(l10n, kind, shown);
      final looks = (
        _part,
        view?.libraryKey,
        remote,
        (index, group.length),
        shown,
        _moving != null,
        _moving == key,
        autofocus,
        toggleText,
      );
      if (_rows[key] case (final before, final row) when before == looks) return row;
      final row = _ArrangeRow(
        key: ValueKey(key),
        rowKey: key,
        home: !_bar,
        library: view?.libraryKey,
        node: _node(key),
        of: group.length,
        index: index,
        shown: shown,
        moving: _moving == key,
        autofocus: autofocus,
        toggleText: toggleText,
        onStep: (by) => _move(_groupOf(key), index, index + by),
        onToggle: !_bar || canLeaveBar(key) ? () => _show(key, !shown) : null,
        onPress: switch ((remote, shown)) {
          (true, _) when _moving != null => _putDown,
          (true, true) when group.length > 1 => () => _pickUp(key),
          (true, false) || (false, false) => () => _show(key, true),
          _ => null,
        },
        onOptions: (context, name) => _options(context, key, name, _groupOf(key), shown),
      );
      _rows[key] = (looks, row);
      return row;
    }

    SliverToBoxAdapter box(Widget child, {double top = 0, double bottom = 0}) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.only(top: top, bottom: bottom),
        child: child,
      ),
    );

    // A finger or a mouse has the bar itself in hand; a remote the list.
    final byHand = _bar && phone && !remote;
    List<Widget> list() => [
      if (byHand) box(const BarEditor(), top: 12),
      if (!byHand)
        for (final (index, (title, keys)) in groups.indexed)
          if (keys.isNotEmpty) ...[
            box(LookSectionLabel(title)),
            if (locked != null && index == 0) box(_LockedRow(rowKey: locked, home: !_bar)),
            SliverReorderableList(
              itemCount: loose[index].length,
              onReorderItem: (from, to) => _move(loose[index], from, to),
              proxyDecorator: (child, _, _) => Material(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
                elevation: 6,
                child: child,
              ),
              itemBuilder: (context, at) => row(loose[index][at], loose[index], at),
            ),
          ],
      if (hidden.isNotEmpty && !byHand) ...[
        box(
          LookSectionLabel(
            home
                ? l10n.labelNotOnHome
                : !_bar
                ? l10n.arrangeNotOnPage
                : phone
                ? l10n.arrangeNotInBar
                : l10n.arrangeNotInSideBar,
          ),
          top: 8,
        ),
        SliverList.builder(
          itemCount: hidden.length,
          itemBuilder: (context, at) => row(hidden[at], const [], at, shown: false),
        ),
      ],
      box(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            LookButton(
              role: LookRole.secondary,
              icon: const Icon(IconsaxPlusLinear.add),
              onFocusChanged: _reveal,
              onTap: () => showNewLabel(context),
              child: Text(l10n.labelNew),
            ),
            LookButton(
              role: LookRole.secondary,
              icon: const Icon(IconsaxPlusLinear.refresh),
              onFocusChanged: _reveal,
              onTap: _reset,
              child: Text(l10n.arrangeReset),
            ),
            if (view != null && libraries.length > 1)
              LookButton(
                role: LookRole.secondary,
                icon: const Icon(IconsaxPlusLinear.copy),
                onFocusChanged: _reveal,
                onTap: () => _spread(view),
                child: Text(l10n.arrangeForAll),
              ),
          ],
        ),
        top: 16,
      ),
      if (home) ...[
        box(LookSectionLabel(l10n.arrangeDevices), top: 16),
        box(
          LookActionRow(
            title: l10n.arrangeOwnTelevision,
            subtitle: !apart
                ? l10n.arrangeSameEverywhere
                : television
                ? l10n.arrangeNowTelevision
                : l10n.arrangeNowOthers,
            leading: const Icon(IconsaxPlusLinear.monitor),
            trailing: LookStateMark(kind: LookMarkKind.toggle, value: apart),
            onTap: () => _arrangement.setTelevisionApart(!apart),
          ),
        ),
        // The rest of what makes up Home, where it is looked for.
        box(const _RestOfHome(), top: 24),
      ],
    ];

    return PopScope(
      canPop: _moving == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _putDown(cancel: true);
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => _onKey(loose, event),
        child: DetailScaffold(
          label: l10n.arrange,
          content: (context, padding) => Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                SizedBox(height: MediaQuery.paddingOf(context).top + AdaptiveLayout.of(context).topBarHeight + 60),
                DetailTitleLine(
                  child: Text(
                    l10n.arrange,
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    LookChip(
                      label: Text(l10n.arrangeChipHome),
                      icon: const Icon(IconsaxPlusLinear.home_1),
                      selected: home,
                      onTap: () => _switch(_Part.home),
                    ),
                    if (libraries.isNotEmpty)
                      LookChip(
                        label: Text(l10n.arrangeChipLibraries),
                        icon: const Icon(IconsaxPlusLinear.book_1),
                        selected: view != null,
                        onTap: () => _switch(_Part.library),
                      ),
                    LookChip(
                      label: Text(phone ? l10n.arrangeChipBar : l10n.arrangeChipSideBar),
                      icon: const Icon(IconsaxPlusLinear.menu_1),
                      selected: _bar,
                      onTap: () => _switch(_Part.bar),
                    ),
                  ],
                ),
                if (view != null && libraries.length > 1)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final library in libraries)
                        LookChip(
                          label: Text(library.name),
                          icon: Icon(library.collectionType.iconOutlined),
                          selected: library.id == view.id,
                          onTap: () => _switch(_Part.library, library: library.id),
                        ),
                    ],
                  ),
                if (_hint(l10n, kind, remote) case final hint?)
                  Text(hint, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          slivers: (context, padding) => [
            SliverPadding(
              padding: padding.copyWith(bottom: 48),
              sliver: SliverCrossAxisGroup(
                slivers: [
                  SliverCrossAxisExpanded(flex: 5, sliver: SliverMainAxisGroup(slivers: list())),
                  if (wide) ...[
                    const SliverConstrainedCrossAxis(maxExtent: 32, sliver: SliverToBoxAdapter()),
                    SliverCrossAxisExpanded(
                      flex: 4,
                      sliver: SliverToBoxAdapter(
                        child: ArrangePreview(
                          bar: _bar,
                          library: view?.libraryKey,
                          rows: _bar ? null : [?locked, ...shown.where((key) => key != locked)],
                          entries: _bar ? shown : null,
                          moving: _moving,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _reveal(bool focused) {
    if (focused) FocusManager.instance.primaryFocus?.context?.ensureVisible();
  }

  String? _hint(AppLocalizations l10n, BarKind kind, bool remote) => [
    if (remote) _moving == null ? l10n.arrangeRemoteHint : l10n.arrangeRemoteMoving,
    if (_view case final view? when _moving == null) l10n.arrangeLibraryHint(view.name),
    if (_bar && _moving == null)
      switch (kind) {
        BarKind.phone => l10n.arrangeBarOwnPhone,
        BarKind.desktop => l10n.arrangeBarOwnDesktop,
        BarKind.television => l10n.arrangeBarOwnTelevision,
      },
  ].join('\n').nullIfEmpty;
}

/// What there is to arrange.
enum _Part { home, library, bar }

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

bool _continueIsBanner(HomeSettingsModel settings) =>
    settings.homeBanner == HomeBanner.detailedBanner &&
    settings.carouselSettings.isContinue &&
    settings.nextUp == HomeNextUp.combined;

/// The settings under the rows, that a row being moved leaves as they are.
class _RestOfHome extends ConsumerWidget {
  const _RestOfHome();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ...buildClientSettingsDashboard(context, ref),
      const SizedBox(height: 12),
      ...buildClientSettingsContinue(context, ref),
    ],
  );
}

/// Home in the bar, or the row the banner is: there, and nothing to do with it
/// here.
class _LockedRow extends ConsumerWidget {
  const _LockedRow({required this.rowKey, required this.home});

  final String rowKey;
  final bool home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = placedLook(context, ref.read, rowKey, home: home);
    if (look == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    return Padding(
      // In line with the rows under it: their handle, their icon, their name.
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          if (!remote)
            SizedBox(
              width: 44,
              child: Icon(IconsaxPlusLinear.lock_1, size: 18, color: theme.colorScheme.onSurfaceVariant),
            ),
          SizedBox(width: LookRowMetrics.inset.left + LookRowMetrics.padding.left),
          SizedBox(
            width: LookRowMetrics.leadingWidth,
            child: Icon(look.boldIcon, size: LookRowMetrics.iconSize),
          ),
          const SizedBox(width: LookRowMetrics.gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(look.name, style: theme.textTheme.bodyLarge),
                Text(
                  home ? context.localized.arrangeInBanner : context.localized.arrangeAlwaysFirst,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ArrangeRow extends ConsumerWidget {
  const _ArrangeRow({
    required this.rowKey,
    required this.home,
    required this.library,
    required this.node,
    required this.of,
    required this.index,
    required this.shown,
    required this.moving,
    required this.autofocus,
    required this.toggleText,
    required this.onStep,
    required this.onToggle,
    required this.onPress,
    required this.onOptions,
    super.key,
  });

  final String rowKey;
  final bool home;

  /// The library whose page it is a row of, rather than Home.
  final LibraryKey? library;
  final FocusNode node;

  /// How many there are to move it among.
  final int of;
  final int index;
  final bool shown;
  final bool moving;
  final bool autofocus;
  final String toggleText;
  final void Function(int by) onStep;
  final VoidCallback? onToggle;

  /// Null for the row's menu.
  final VoidCallback? onPress;
  final void Function(BuildContext context, String name) onOptions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final look = placedLook(context, ref.watch, rowKey, home: home);
    if (look == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final device = AdaptiveLayout.inputDeviceOf(context);
    final remote = device == InputDevice.dPad;
    final draggable = shown && !remote && of > 1;
    final subtitle = _subtitle(context, ref);

    final row = LookActionRow(
      title: look.name,
      subtitle: subtitle,
      leading: Icon(shown ? look.boldIcon : look.icon),
      focusNode: node,
      autofocus: autofocus,
      trailing: remote
          ? Icon(
              moving
                  ? IconsaxPlusLinear.arrow_3
                  : shown
                  ? null
                  : IconsaxPlusLinear.add_circle,
              size: 20,
            )
          : null,
      onTap: onPress ?? () => onOptions(context, look.name),
      onLongPress: moving ? null : () => onOptions(context, look.name),
    );

    final Widget line = Row(
      children: [
        if (!remote)
          SizedBox(
            width: 44,
            height: 48,
            child: draggable
                ? ReorderableDragStartListener(
                    index: index,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Icon(IconsaxPlusLinear.menu, size: 18, color: colors.onSurfaceVariant),
                    ),
                  )
                : null,
          ),
        Expanded(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              if (focused && remote) context.ensureVisible();
            },
            child: row,
          ),
        ),
        if (device == InputDevice.pointer && draggable) ...[
          LookIconButton(
            icon: const Icon(IconsaxPlusLinear.arrow_up_1),
            tooltip: l10n.arrangeMoveUp,
            onTap: index == 0 ? null : () => onStep(-1),
          ),
          LookIconButton(
            icon: const Icon(IconsaxPlusLinear.arrow_down),
            tooltip: l10n.arrangeMoveDown,
            onTap: index == of - 1 ? null : () => onStep(1),
          ),
        ],
        if (!remote)
          SizedBox.square(
            dimension: 44,
            child: onToggle == null
                ? null
                : LookIconButton(
                    size: 44,
                    icon: Icon(shown ? IconsaxPlusLinear.minus_cirlce : IconsaxPlusLinear.add_circle),
                    tooltip: toggleText,
                    onTap: onToggle,
                  ),
          ),
      ],
    );
    // Picked up: raised off the list, as it is under a finger.
    return Material(
      type: moving ? MaterialType.canvas : MaterialType.transparency,
      color: moving ? colors.surfaceContainerHighest : null,
      elevation: moving ? 6 : 0,
      borderRadius: BorderRadius.circular(16),
      child: line,
    );
  }

  String? _subtitle(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    if (!home) return rowKey == HomeTabs.search.name ? l10n.arrangeStays : null;
    if (rowKey == HomeRowKeys.suggestions) return l10n.arrangeSuggestionsDesc;
    if (rowKey == HomeRowKeys.genres) return l10n.arrangeGenresDesc;
    if (!shown || !rowKey.startsWith(HomeRowKeys.label)) return null;
    final id = rowKey.substring(HomeRowKeys.label.length);
    final contents = switch (library) {
      final library? => libraryLabelProvider((id: id, library: library)),
      null => labelContentsProvider((id: id, row: true)),
    };
    final (count, more, waiting) = ref.watch(
      contents.select(
        (contents) => (
          contents?.items.length ?? 0,
          contents?.more ?? false,
          (contents?.loading ?? false) || (contents?.failed ?? false),
        ),
      ),
    );
    if (count == 0) return waiting ? null : l10n.arrangeEmptyLabel;
    return more ? null : l10n.labelTitleCount(count);
  }
}
